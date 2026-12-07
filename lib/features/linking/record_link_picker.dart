import 'dart:async';

import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/linking/link_graph.dart';

import 'link_graph_service.dart';

/// One picker for every editor, including links between notes, journal entries,
/// strategies, tickers, and Community Topic Discussions.
Future<AppLinkRef?> showRecordLinkPicker(
  BuildContext context, {
  AppLinkKind? sourceKind,
  String? sourceId,
  AppLinkKind? initialKind,
}) => UiDialog.show<AppLinkRef>(
  context,
  maxWidth: 580,
  child: _RecordLinkPicker(
    sourceKind: sourceKind,
    sourceId: sourceId,
    initialKind: initialKind,
  ),
);

class _RecordLinkPicker extends StatefulWidget {
  const _RecordLinkPicker({
    this.sourceKind,
    this.sourceId,
    this.initialKind,
  });
  final AppLinkKind? sourceKind;
  final String? sourceId;
  final AppLinkKind? initialKind;
  @override
  State<_RecordLinkPicker> createState() => _RecordLinkPickerState();
}

class _RecordLinkPickerState extends State<_RecordLinkPicker> {
  static const List<AppLinkKind> _pickerKinds = <AppLinkKind>[
    AppLinkKind.note,
    AppLinkKind.journal,
    AppLinkKind.strategy,
    AppLinkKind.communityDiscussion,
    AppLinkKind.ticker,
  ];

  String query = '';
  AppLinkKind? kind;

  @override
  void initState() {
    super.initState();
    kind = widget.initialKind;
    unawaited(AppLinkGraphScope.service.ensureDiscussionsLoaded());
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<AppLinkGraph>(
    stream: AppLinkGraphScope.service.watch(),
    initialData: AppLinkGraphScope.service.current,
    builder: (context, snapshot) {
      final graph = snapshot.data ?? AppLinkGraph.empty;
      final refs = <String, AppLinkRef>{};
      for (final type in _pickerKinds) {
        for (final ref in graph.options(type, query: query)) {
          refs['${type.name}:${ref.id}'] = ref;
        }
      }

      final visible = refs.values
          .where(
            (r) =>
                (kind == null || r.kind == kind) &&
                !(r.kind == widget.sourceKind && r.id == widget.sourceId),
          )
          .toList();
      final bool isDiscussionMode = kind == AppLinkKind.communityDiscussion;
      return UiDialog(
        title: isDiscussionMode
            ? 'Link a Community Discussion'
            : 'Link your thinking',
        description: isDiscussionMode
            ? 'Embed a live Topic Discussion preview card (status, votes, consensus, and R:R setup) right inside your document.'
            : 'Connect a note, trade, playbook, Community Discussion, or instrument. Backlinks and live previews update automatically.',
        content: SizedBox(
          height: context.sz(390),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              UiInput.search(
                value: query,
                hintText: isDiscussionMode
                    ? 'Search discussions by title, #number, topic, or \$ticker'
                    : 'Find a title, discussion, or symbol',
                onChanged: (v) => setState(() => query = v),
              ),
              const UiGap.v(12),
              UiSelect<String>(
                value: kind?.name ?? 'all',
                expand: true,
                options: [
                  const UiOption(value: 'all', label: 'Everything'),
                  for (final type in _pickerKinds)
                    UiOption(value: type.name, label: type.plural),
                ],
                onChanged: (v) => setState(
                  () => kind = v == 'all' ? null : AppLinkKind.values.byName(v),
                ),
              ),
              const UiGap.v(12),
              Expanded(
                child: visible.isEmpty
                    ? UiEmptyState(
                        title: isDiscussionMode
                            ? 'No matching discussions'
                            : 'No matching records',
                        message: isDiscussionMode
                            ? 'Try another keyword, topic, or ticker.'
                            : 'Try another title or symbol.',
                      )
                    : ListView.builder(
                        itemCount: visible.length,
                        itemBuilder: (context, i) => AppLinkRefTile(
                          ref: visible[i],
                          onTap: () => Navigator.of(context).pop(visible[i]),
                        ),
                      ),
              ),
            ],
          ),
        ),
        actions: [
          UiButton(
            label: 'Cancel',
            variant: UiVariant.ghost,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
    },
  );
}
