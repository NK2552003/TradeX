import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/strategies/data/strategies_repository.dart';

/// Result returned when a trader creates a new Community Topic or Strategy Hub.
@immutable
class CommunityCreateTopicResult {
  const CommunityCreateTopicResult({
    required this.topic,
    this.strategy,
  });

  final CommunityTopic topic;
  final AppStrategy? strategy;
}

/// Modal dialog allowing traders to create a dedicated Community Topic either
/// directly from one of their own AlphaJournal Strategies or as a custom topic.
class CommunityCreateTopicDialog extends StatefulWidget {
  const CommunityCreateTopicDialog({
    super.key,
    required this.communityRepo,
    this.strategiesLoader,
    this.initialMode = 'strategy',
  });

  final CommunityRepository communityRepo;
  final Future<List<AppStrategy>> Function()? strategiesLoader;
  final String initialMode;

  static Future<CommunityCreateTopicResult?> show(
    BuildContext context, {
    required CommunityRepository communityRepo,
    Future<List<AppStrategy>> Function()? strategiesLoader,
    String initialMode = 'strategy',
  }) {
    return UiDialog.show<CommunityCreateTopicResult>(
      context,
      maxWidth: 560,
      child: CommunityCreateTopicDialog(
        communityRepo: communityRepo,
        strategiesLoader: strategiesLoader,
        initialMode: initialMode,
      ),
    );
  }

  @override
  State<CommunityCreateTopicDialog> createState() =>
      _CommunityCreateTopicDialogState();
}

class _CommunityCreateTopicDialogState
    extends State<CommunityCreateTopicDialog> {
  static const List<String> _emojiChoices = <String>[
    '🎯',
    '📈',
    '⚡',
    '📐',
    '🧠',
    '🏦',
    '🪙',
    '📊',
    '🔥',
    '💬',
  ];

  static const List<UiOption<String>> _categoryOptions = <UiOption<String>>[
    UiOption<String>(value: 'strategies', label: 'Strategies & Playbooks'),
    UiOption<String>(value: 'markets', label: 'Markets & Setups'),
    UiOption<String>(value: 'options', label: 'Options & F&O'),
    UiOption<String>(value: 'macro', label: 'Macro & Earnings'),
    UiOption<String>(value: 'psychology', label: 'Psychology & Risk'),
  ];

  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();

  late String _mode;
  String _emoji = '🎯';
  String _category = 'strategies';
  bool _loadingStrategies = true;
  bool _submitting = false;
  String? _error;
  List<AppStrategy> _strategies = const <AppStrategy>[];
  AppStrategy? _selectedStrategy;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _nameCtrl.addListener(() {
      if (mounted) setState(() {});
    });
    _loadStrategies();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadStrategies() async {
    setState(() => _loadingStrategies = true);
    try {
      final loader =
          widget.strategiesLoader ?? StrategiesRepositoryScope.repository.fetchAll;
      final list = await loader();
      if (!mounted) return;
      setState(() {
        _strategies = list;
        _loadingStrategies = false;
        if (list.isEmpty && _mode == 'strategy') {
          _mode = 'custom';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _strategies = const <AppStrategy>[];
        _loadingStrategies = false;
      });
    }
  }

  void _pickStrategy(AppStrategy strategy) {
    final trimmedSummary = (strategy.summary ?? '').trim();
    final metricLine = strategy.trades > 0
        ? '${strategy.trades} trades · ${strategy.winRate.toStringAsFixed(1)}% win rate · ${strategy.avgR.toStringAsFixed(2)}R avg'
        : 'Strategy discussion & peer review hub';
    final autoDesc = trimmedSummary.isNotEmpty
        ? '$trimmedSummary ($metricLine)'
        : metricLine;
    setState(() {
      _selectedStrategy = strategy;
      _nameCtrl.text = strategy.name.trim().length > 48
          ? strategy.name.trim().substring(0, 48)
          : strategy.name.trim();
      _descCtrl.text =
          autoDesc.length > 220 ? '${autoDesc.substring(0, 217)}…' : autoDesc;
      _emoji = '🎯';
      _category = 'strategies';
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final cleanName = _nameCtrl.text.trim();
    if (cleanName.length < 2 || cleanName.length > 48) {
      setState(() => _error = 'Topic name must be between 2 and 48 characters.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final topic = await widget.communityRepo.createOrGetTopic(
        name: cleanName,
        emoji: _emoji,
        description: _descCtrl.text.trim(),
        category: _category,
        linkedStrategyId: _selectedStrategy?.id,
        isStrategyTopic: _mode == 'strategy' || _selectedStrategy != null,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        CommunityCreateTopicResult(topic: topic, strategy: _selectedStrategy),
      );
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
    final previewSlug = CommunityTopic.normalizeSlug(_nameCtrl.text);

    return UiDialog(
      title: 'Create Discussion Topic',
      description:
          'Launch a dedicated topic hub for your own strategy playbook or any market theme.',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            UiToggleGroup<String>(
              value: _mode,
              variant: UiToggleGroupVariant.segmented,
              size: UiSize.sm,
              options: const <UiToggleOption<String>>[
                UiToggleOption<String>(
                  value: 'strategy',
                  label: 'From My Strategy',
                ),
                UiToggleOption<String>(
                  value: 'custom',
                  label: 'Custom Topic',
                ),
              ],
              onChanged: (val) => setState(() {
                _mode = val;
                if (val == 'custom') _selectedStrategy = null;
              }),
            ),
            UiGap.v(theme.spacing.sm),
            if (_error != null) ...<Widget>[
              UiCallout(
                title: 'Unable to create topic',
                message: _error!,
                intent: UiIntent.danger,
              ),
              UiGap.v(theme.spacing.sm),
            ],
            if (_mode == 'strategy') ...<Widget>[
              Text(
                'Pick one of your strategies to auto-fill the topic hub',
                style: context.uiText.caption.copyWith(
                  color: colors.foregroundMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              UiGap.v(theme.spacing.xs),
              if (_loadingStrategies)
                const UiSkeleton(height: 112)
              else if (_strategies.isEmpty)
                UiCallout(
                  title: 'No saved strategies yet',
                  message:
                      'Create a strategy in your Writing Desk or switch to Custom Topic to start a hub right away.',
                  intent: UiIntent.info,
                  action: UiButton(
                    label: 'Custom Topic',
                    size: UiSize.xs,
                    variant: UiVariant.soft,
                    onPressed: () => setState(() => _mode = 'custom'),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: context.sz(190)),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _strategies.length,
                    separatorBuilder: (_, _) => UiGap.v(theme.spacing.xs),
                    itemBuilder: (ctx, idx) {
                      final s = _strategies[idx];
                      final selected = _selectedStrategy?.id == s.id;
                      return Material(
                        color: selected
                            ? colors.primary.withValues(alpha: 0.1)
                            : colors.surfaceMuted.withValues(alpha: 0.45),
                        shape: RoundedRectangleBorder(
                          borderRadius: ctx.radius(theme.radii.md),
                          side: BorderSide(
                            color: selected ? colors.primary : colors.border,
                            width: selected ? 1.5 : theme.borders.hairline,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _pickStrategy(s),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: ctx.sp(theme.spacing.sm),
                              vertical: ctx.sp(theme.spacing.xs + 2),
                            ),
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  selected
                                      ? Icons.check_circle_rounded
                                      : Icons.track_changes_rounded,
                                  size: ctx.sz(18),
                                  color: selected
                                      ? colors.primary
                                      : colors.foregroundMuted,
                                ),
                                UiGap.h(theme.spacing.xs),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Text(
                                        s.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ctx.uiText.bodyStrong.copyWith(
                                          color: colors.foreground,
                                        ),
                                      ),
                                      Text(
                                        s.trades > 0
                                            ? '${s.category ?? 'Strategy'} · ${s.trades} trades · ${s.winRate.toStringAsFixed(0)}% win'
                                            : (s.summary?.trim().isNotEmpty ==
                                                      true
                                                  ? s.summary!.trim()
                                                  : (s.category ??
                                                        'Personal Strategy Playbook')),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ctx.uiText.caption.copyWith(
                                          color: colors.foregroundMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (selected)
                                  const UiBadge(
                                    label: 'Linked',
                                    intent: UiIntent.primary,
                                    variant: UiBadgeVariant.soft,
                                    size: UiSize.xs,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              UiGap.v(theme.spacing.md),
            ],
            UiField(
              label: 'Topic Icon',
              child: Wrap(
                spacing: context.sp(theme.spacing.xs),
                runSpacing: context.sp(theme.spacing.xs),
                children: <Widget>[
                  for (final em in _emojiChoices)
                    UiBadge(
                      label: em,
                      size: UiSize.md,
                      intent: _emoji == em
                          ? UiIntent.primary
                          : UiIntent.neutral,
                      variant: _emoji == em
                          ? UiBadgeVariant.solid
                          : UiBadgeVariant.soft,
                      onTap: () => setState(() => _emoji = em),
                    ),
                ],
              ),
            ),
            UiGap.v(theme.spacing.sm),
            UiInput(
              key: const ValueKey<String>('create-topic-name-input'),
              controller: _nameCtrl,
              label: 'Topic Name',
              hintText: _mode == 'strategy'
                  ? 'e.g., Opening Range Breakout Playbook'
                  : 'e.g., BankNifty Expiry Gamma',
              maxLength: 48,
              helperText: _nameCtrl.text.trim().isEmpty
                  ? null
                  : 'Slug: #$previewSlug',
            ),
            UiGap.v(theme.spacing.sm),
            UiSelect<String>(
              label: 'Topic Category',
              value: _category,
              expand: true,
              options: _categoryOptions,
              onChanged: (v) => setState(() => _category = v),
            ),
            UiGap.v(theme.spacing.sm),
            UiTextarea(
              key: const ValueKey<String>('create-topic-desc-input'),
              controller: _descCtrl,
              label: 'Short Description',
              rows: 2,
              maxRows: 4,
              hintText:
                  'What setups, rules, or peer-review feedback belong in this topic?',
              showCounter: false,
            ),
          ],
        ),
      ),
      actions: <Widget>[
        UiButton(
          label: 'Cancel',
          variant: UiVariant.ghost,
          size: UiSize.sm,
          rounded: true,
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        ),
        UiButton(
          key: const ValueKey<String>('create-topic-submit-btn'),
          label: _submitting ? 'Creating…' : 'Create Topic',
          leadingIcon: Icons.add_circle_outline_rounded,
          variant: UiVariant.primary,
          size: UiSize.sm,
          rounded: true,
          loading: _submitting,
          onPressed: _submitting ? null : _submit,
        ),
      ],
    );
  }
}
