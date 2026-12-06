import 'dart:async';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import '../data/asset_market_repository.dart';
import '../models/market_snapshot.dart';
import 'market_overview_view.dart';
import 'market_layout.dart';
import 'market_visuals.dart';

class MarketCoverageView extends StatefulWidget {
  const MarketCoverageView({
    super.key,
    required this.snapshot,
    required this.repository,
    required this.onInstrument,
    this.searchQuery = '',
  });
  final MarketSnapshot snapshot;
  final AssetMarketRepository repository;
  final ValueChanged<MarketInstrument> onInstrument;
  final String searchQuery;
  @override
  State<MarketCoverageView> createState() => _MarketCoverageViewState();
}

class _MarketCoverageViewState extends State<MarketCoverageView> {
  late Future<dynamic> _future = _loadDirectory();
  String _status = 'all';
  int _page = 0;
  Timer? _searchDebounce;

  bool get _isLazyDatabase => widget.repository.usesDatabase;

  @override
  void didUpdateWidget(covariant MarketCoverageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isLazyDatabase) return;
    if (oldWidget.repository != widget.repository) {
      _searchDebounce?.cancel();
      _page = 0;
      _future = _loadDirectory();
    } else if (oldWidget.searchQuery != widget.searchQuery) {
      _searchDebounce?.cancel();
      _searchDebounce = Timer(const Duration(milliseconds: 300), () {
        if (!mounted) return;
        setState(() {
          _page = 0;
          _future = _loadDirectory();
        });
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    super.dispose();
  }

  Future<dynamic> _loadDirectory() async {
    if (_isLazyDatabase) {
      return widget.repository.loadCoveragePage(
        page: _page,
        pageSize: 30,
        query: widget.searchQuery,
      );
    }
    final data = await widget.repository.safeRead('tickers/universe');
    if (data is List && data.isNotEmpty) return data;
    // Single JSON file fallback: construct directory rows from available snapshot quotes
    return [
      for (final q in widget.snapshot.instruments)
        {
          'ticker': q.symbol,
          'name': q.name,
          'market': q.market,
          'price': q.price,
        },
    ];
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<dynamic>(
    future: _future,
    builder: (context, result) {
      if (result.hasError) {
        return UiEmptyState(
          title: 'Directory unavailable',
          message: 'Check your connection and try loading the directory again.',
          actionLabel: 'Retry',
          onActionPressed: () {
            setState(() {
              _future = _loadDirectory();
            });
          },
        );
      }
      if (!result.hasData) {
        return UiSkeleton.card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  UiSkeleton.heading(width: 140),
                  UiSkeleton.badge(width: 60, height: 20),
                ],
              ),
              UiGap.v(context.ui.spacing.md),
              UiSkeleton.table(rows: 6, columns: 4),
            ],
          ),
        );
      }
      final manifest = widget.snapshot.manifest;
      final quotes = {for (final q in widget.snapshot.instruments) q.symbol: q};
      final bool pagedDb =
          result.data is MarketPageResult<Map<String, dynamic>>;
      final int totalDirectoryCount = pagedDb
          ? (result.data as MarketPageResult<Map<String, dynamic>>).totalCount
          : (result.data as List).length;
      final directory = pagedDb
          ? (result.data as MarketPageResult<Map<String, dynamic>>).items
          : (result.data as List).whereType<Map>().toList();
      final query = widget.searchQuery.trim().toLowerCase();
      final rows = pagedDb
          ? directory.where((r) {
              final hasQuote =
                  r['has_quote'] == true || quotes.containsKey(r['ticker']);
              return _status == 'all' ||
                  (_status == 'priced' ? hasQuote : !hasQuote);
            }).toList()
          : directory.where((r) {
              final q = quotes[r['ticker']];
              return (_status == 'all' ||
                      (_status == 'priced' ? q != null : q == null)) &&
                  '$r ${q?.name ?? ''}'.toLowerCase().contains(query);
            }).toList();
      final totalQuotesCount = pagedDb
          ? (manifest['quote_count'] as num? ?? quotes.length).toInt()
          : quotes.length;
      final directoryMarkets = <String, num>{};
      if (pagedDb) {
        directoryMarkets['US'] = totalDirectoryCount;
      } else {
        for (final row in directory) {
          final market = '${row['market'] ?? 'Other'}';
          directoryMarkets.update(market, (n) => n + 1, ifAbsent: () => 1);
        }
      }
      final pageCount = (totalDirectoryCount / 30).ceil();
      return MarketTwoPanel(
        secondary: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            UiCard(
              title: 'Coverage health',
              subtitle: 'Availability across the exported directory',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  UiStatStrip(
                    stats: [
                      UiStat(
                        label: 'Directory symbols',
                        value: '$totalDirectoryCount',
                      ),
                      UiStat(
                        label: 'Quotes available',
                        value: '$totalQuotesCount',
                      ),
                      UiStat(
                        label: 'Price histories',
                        value: '${manifest['history_count'] ?? 0}',
                      ),
                      UiStat(
                        label: 'Full detail records',
                        value: '${manifest['detail_count'] ?? 0}',
                      ),
                    ],
                  ),
                  UiGap.v(context.ui.spacing.md),
                  UiProgressBar(
                    value: totalDirectoryCount == 0
                        ? 0
                        : (pagedDb
                              ? (totalQuotesCount / totalDirectoryCount).clamp(
                                  0.0,
                                  1.0,
                                )
                              : directory
                                        .where(
                                          (r) =>
                                              quotes.containsKey(r['ticker']),
                                        )
                                        .length /
                                    directory.length),
                    label: 'Directory symbols with a quote',
                    intent: UiIntent.success,
                    valueFormatter: (v) => '${v.toStringAsFixed(1)}%',
                  ),
                  UiGap.v(context.ui.spacing.md),
                  UiProgressBar(
                    value: totalQuotesCount == 0
                        ? 0
                        : ((manifest['detail_count'] as num? ?? 0) /
                                  totalQuotesCount)
                              .clamp(0.0, 1.0),
                    label: 'Quoted symbols with a full dossier',
                    intent: UiIntent.primary,
                    valueFormatter: (v) {
                      final details = manifest['detail_count'] as num? ?? 0;
                      if (v > 0 && v < 1) {
                        return '${v.toStringAsFixed(2)}% ($details profiles)';
                      }
                      return '${v.toStringAsFixed(1)}%';
                    },
                  ),
                  UiGap.v(context.ui.spacing.lg),
                  UiCallout(
                    title: 'Snapshot coverage',
                    message:
                        'This package contains ${manifest['history_count'] ?? 0} price histories and ${manifest['detail_count'] ?? 0} full profiles for $totalQuotesCount quotes. The source export referenced ${manifest['source_history_count'] ?? manifest['history_count'] ?? 0} histories; unavailable files are not plotted.',
                  ),
                  UiGap.v(context.ui.spacing.md),
                  Text(
                    'Snapshot exported ${marketSnapshotDate(manifest)}',
                    style: context.uiText.caption,
                  ),
                ],
              ),
            ),
            UiGap.v(context.ui.spacing.md),
            MarketDistributionCard(
              title: 'Directory by market',
              subtitle: 'All exported ticker symbols',
              values: directoryMarkets,
            ),
          ],
        ),
        primary: UiCard(
          title: 'Ticker directory',
          subtitle: pagedDb
              ? '${rows.length} on this page · $totalDirectoryCount total'
              : '${rows.length} matching symbols',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              UiSelect<String>(
                value: _status,
                options: const [
                  UiOption(label: 'All directory symbols', value: 'all'),
                  UiOption(label: 'Quote available', value: 'priced'),
                  UiOption(label: 'No quote in snapshot', value: 'missing'),
                ],
                onChanged: (v) => setState(() => _status = v),
              ),
              UiGap.v(context.ui.spacing.md),
              UiTable<Map>(
                key: ValueKey('${widget.searchQuery}/$_status/$_page'),
                rows: rows,
                pageSize: 30,
                stackOnMobile: true,
                columns: [
                  UiTableColumn(
                    header: 'Symbol',
                    cell: (c, r) =>
                        Text('${r['ticker']}', style: c.uiText.bodyStrong),
                    compare: (a, b) =>
                        '${a['ticker']}'.compareTo('${b['ticker']}'),
                  ),
                  UiTableColumn(
                    header: 'Market',
                    cell: (c, r) => Text('${r['market'] ?? 'US'}'),
                  ),
                  UiTableColumn(
                    header: 'Company',
                    flex: 2,
                    cell: (c, r) => Text(
                      quotes[r['ticker']]?.name ?? '${r['name'] ?? '—'}',
                    ),
                  ),
                  UiTableColumn(
                    header: 'Availability',
                    cell: (c, r) {
                      final hasQuote =
                          r['has_quote'] == true ||
                          quotes.containsKey(r['ticker']);
                      return UiBadge(
                        label: hasQuote ? 'Quote available' : 'No quote',
                        intent: hasQuote ? UiIntent.success : UiIntent.neutral,
                      );
                    },
                  ),
                ],
                onRowTap: (r) {
                  final quote = quotes[r['ticker']];
                  widget.onInstrument(
                    quote ??
                        MarketInstrument.fromJson(
                          {
                            'ticker': r['ticker'],
                            'market': r['market'] ?? 'US',
                            'price':
                                (r['price'] as num?)?.toDouble() ?? double.nan,
                            'change_pct':
                                (r['change_pct'] as num?)?.toDouble() ?? 0,
                          },
                          {'name': r['name'] ?? r['ticker']},
                        ),
                  );
                },
              ),
              if (pagedDb && pageCount > 1) ...[
                UiGap.v(context.ui.spacing.sm),
                UiPagination(
                  page: _page.clamp(0, pageCount - 1),
                  pageCount: pageCount,
                  onPageChanged: (next) {
                    setState(() {
                      _page = next;
                      _future = _loadDirectory();
                    });
                  },
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}
