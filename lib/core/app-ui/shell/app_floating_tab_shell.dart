import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../flutter-ui/flutter_ui.dart';

/// Translucent capsule pill tab bar shared across floating mobile/tablet
/// workspaces (Community feeds and opened calculators).
///
/// Avoids [BackdropFilter] over scroll views so scrolling remains GPU-smooth.
class AppPillTabBar extends StatelessWidget {
  const AppPillTabBar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onChanged,
    this.trailing,
    this.expandTabs = false,
  });

  final List<String> tabs;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final Widget? trailing;
  final bool expandTabs;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool isDark = theme.brightness == Brightness.dark;
    final bool isMobile = context.uiRes.isMobile;
    final BorderRadius pillRadius = context.radius(theme.radii.pill);

    return RepaintBoundary(
      child: Container(
        height: context.sz(44),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        decoration: BoxDecoration(
          color: theme.colors.surface.withValues(alpha: isDark ? 0.94 : 0.96),
          borderRadius: pillRadius,
          border: Border.all(
            color: theme.colors.border.withValues(alpha: 0.72),
            width: theme.borders.hairline,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: expandTabs
                  ? Row(
                      children: <Widget>[
                        for (int i = 0; i < tabs.length; i++)
                          Expanded(
                            child: _AppPillTabItem(
                              label: tabs[i],
                              selected: i == selectedIndex,
                              isMobile: isMobile,
                              scaleLabelToFit: true,
                              onTap: () => onChanged(i),
                            ),
                          ),
                      ],
                    )
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (int i = 0; i < tabs.length; i++)
                            _AppPillTabItem(
                              label: tabs[i],
                              selected: i == selectedIndex,
                              isMobile: isMobile,
                              scaleLabelToFit: false,
                              onTap: () => onChanged(i),
                            ),
                        ],
                      ),
                    ),
            ),
            if (trailing != null) ...<Widget>[
              Container(
                height: context.sz(18),
                width: theme.borders.hairline,
                color: theme.colors.border.withValues(alpha: 0.6),
                margin: const EdgeInsets.symmetric(horizontal: 2),
              ),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

class _AppPillTabItem extends StatelessWidget {
  const _AppPillTabItem({
    required this.label,
    required this.selected,
    required this.isMobile,
    required this.scaleLabelToFit,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool isMobile;
  final bool scaleLabelToFit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    final BorderRadius pillRadius = context.radius(theme.radii.pill);
    final Text labelText = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: (selected ? context.uiText.bodyStrong : context.uiText.body)
          .copyWith(
            fontSize: context.fs(isMobile ? 12.5 : 13.5),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected
                ? theme.colors.primary
                : theme.colors.foregroundMuted,
          ),
    );

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: pillRadius,
          onTap: onTap,
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: AnimatedContainer(
            duration: reduceMotion ? Duration.zero : theme.motion.fast,
            height: context.sz(34),
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(
              horizontal: context.sp(
                scaleLabelToFit ? theme.spacing.xs : theme.spacing.sm,
              ) + 2,
            ),
            decoration: BoxDecoration(
              color: selected
                  ? theme.colors.primary.withValues(alpha: 0.16)
                  : Colors.transparent,
              borderRadius: pillRadius,
              border: selected
                  ? Border.all(
                      color: theme.colors.primary.withValues(alpha: 0.4),
                      width: 1,
                    )
                  : Border.all(color: Colors.transparent, width: 1),
              boxShadow: selected
                  ? <BoxShadow>[
                      BoxShadow(
                        color: theme.colors.primary.withValues(alpha: 0.12),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: scaleLabelToFit
                ? FittedBox(fit: BoxFit.scaleDown, child: labelText)
                : labelText,
          ),
        ),
      ),
    );
  }
}

/// Floats a capsule pill tab bar over a full-bleed scrollable body so content
/// starts cleanly below the global header and floating tab bar at rest and
/// glides smoothly behind them while scrolling.
class AppFloatingTabShell extends StatefulWidget {
  const AppFloatingTabShell({
    super.key,
    required this.tabBar,
    required this.body,
    this.banner,
    this.belowTabBar,
    this.useSafeTop,
  });

  final Widget tabBar;
  final Widget body;
  final Widget? banner;

  /// Optional floating control displayed directly below [tabBar] over [body].
  final Widget? belowTabBar;

  /// Whether to offset the floating bar by `MediaQuery.padding.top` (which
  /// includes the mobile/tablet dock shell's global header clearance).
  /// Defaults to [UiResponsive.usesDockShell].
  final bool? useSafeTop;

  @override
  State<AppFloatingTabShell> createState() => _AppFloatingTabShellState();
}

class _AppFloatingTabShellState extends State<AppFloatingTabShell> {
  final GlobalKey _pinnedHeaderKey = GlobalKey();
  double? _measuredHeaderHeight;
  bool _measureScheduled = false;

  @override
  void didUpdateWidget(covariant AppFloatingTabShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.banner == null && oldWidget.banner != null) {
      _measuredHeaderHeight = null;
    }
    _scheduleHeaderMeasure();
  }

  void _scheduleHeaderMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final RenderObject? box = _pinnedHeaderKey.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final double measured = box.size.height;
      if (_measuredHeaderHeight == null ||
          (measured - _measuredHeaderHeight!).abs() > 0.5) {
        setState(() => _measuredHeaderHeight = measured);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool isMobile = context.uiRes.isMobile;
    final bool applySafeTop = widget.useSafeTop ?? context.uiRes.usesDockShell;
    final MediaQueryData media = MediaQuery.of(context);
    final double safeTop = applySafeTop ? media.padding.top : 0.0;
    final double topGap = isMobile ? 6.0 : context.sp(theme.spacing.md);
    final double hPad = isMobile ? 12.0 : context.sp(theme.spacing.md);
    final double barHeight = context.sz(44);
    if (widget.banner != null || _measuredHeaderHeight != null) {
      _scheduleHeaderMeasure();
    }
    final double headerHeight = math.max(
      barHeight,
      _measuredHeaderHeight ?? barHeight,
    );
    final double contentTopOffset =
        safeTop + topGap + headerHeight + context.sp(theme.spacing.xs);

    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: MediaQuery(
            data: media.copyWith(
              padding: media.padding.copyWith(top: contentTopOffset),
            ),
            child: widget.body,
          ),
        ),
        Positioned(
          top: safeTop + topGap,
          left: hPad,
          right: hPad,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              KeyedSubtree(
                key: _pinnedHeaderKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (widget.banner != null) ...<Widget>[
                      widget.banner!,
                      SizedBox(height: context.sp(theme.spacing.xs)),
                    ],
                    widget.tabBar,
                  ],
                ),
              ),
              if (widget.belowTabBar != null) ...<Widget>[
                SizedBox(height: context.sp(theme.spacing.xs)),
                widget.belowTabBar!,
              ],
            ],
          ),
        ),
      ],
    );
  }
}
