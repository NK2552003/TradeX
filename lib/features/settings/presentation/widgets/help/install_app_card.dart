import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
// Both unified libraries are required by the project UI contract.
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/platform/browser_install.dart';
import 'floating_bottom_drawer.dart';
import 'publication_reader.dart';

class InstallAppCard extends StatefulWidget {
  const InstallAppCard({super.key, this.prompt = false});
  final bool prompt;

  static Future<void> showPromptDrawer(BuildContext context) {
    return showFloatingBottomDrawer<void>(
      context,
      maxWidth: 1160,
      blurBackdrop: true,
      barrierLabel: 'Dismiss install prompt',
      builder: (_) => const InstallAppCard(prompt: true),
    );
  }

  @override
  State<InstallAppCard> createState() => _InstallAppCardState();
}

class _InstallAppCardState extends State<InstallAppCard> {
  String? _message;
  bool _busy = false;

  Future<void> _install() async {
    setState(() => _busy = true);
    String result;
    try {
      result = await BrowserInstall.instance.prompt();
    } catch (_) {
      result = 'error';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = switch (result) {
        'accepted' => 'Installation requested. Follow your browser to finish.',
        'dismissed' =>
          'Installation dismissed. You can continue in this browser.',
        'error' =>
          'Installation could not start. Try your browser menu or the guide.',
        _ =>
          'Your browser is not offering an install prompt. See the installation guide.',
      };
    });
    if (result == 'accepted' && widget.prompt && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: BrowserInstall.instance,
    builder: (context, _) {
      final theme = context.ui;
      final colors = theme.colors;
      final installer = BrowserInstall.instance;
      final description = installer.installed
          ? 'AlphaJournal is running as an installed app or installation was confirmed by this browser.'
          : kIsWeb
          ? 'Open AlphaJournal directly from your desktop or home screen. Installation is optional and keeps your plan and privacy choices intact.'
          : 'You are using the device app. Browser installation is available from a supported web browser.';

      final bool expandButtons = !widget.prompt || context.uiRes.isMobile;
      final Widget actions = Wrap(
        alignment: widget.prompt && context.uiRes.isMobile
            ? WrapAlignment.center
            : WrapAlignment.start,
        spacing: context.sp(theme.spacing.sm),
        runSpacing: context.sp(theme.spacing.xs),
        children: [
          if (installer.available)
            UiButton(
              label: 'Install app',
              rounded: widget.prompt,
              expand: expandButtons,
              loading: _busy,
              onPressed: _busy ? null : _install,
            ),
          UiButton(
            label: 'Installation guide',
            variant: UiVariant.outline,
            rounded: widget.prompt,
            expand: expandButtons,
            onPressed: () => PublicationReader.open(context, 'install'),
          ),
          if (widget.prompt)
            UiButton(
              label: 'Not now',
              variant: UiVariant.ghost,
              rounded: true,
              expand: expandButtons,
              alignment: expandButtons ? Alignment.center : null,
              onPressed: _busy
                  ? null
                  : () {
                      installer.dismiss();
                      Navigator.of(context).pop();
                    },
            ),
        ],
      );

      if (widget.prompt) {
        return FloatingBottomDrawerShell(
          key: const ValueKey<String>('install-app-floating-drawer'),
          leading: AppLogoMark(size: theme.sizes.iconXl, rounded: true),
          title: 'Install AlphaJournal',
          description: description,
          onClose: () {
            installer.dismiss();
            Navigator.of(context).maybePop();
          },
          content: LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints constraints) {
              final bool wide =
                  constraints.maxWidth >= 720 &&
                  MediaQuery.textScalerOf(ctx).scale(14.0) <= 17.0;

              final List<({IconData icon, String title, String subtitle})>
              highlights = <({IconData icon, String title, String subtitle})>[
                (
                  icon: Icons.bolt_rounded,
                  title: 'Instant launch',
                  subtitle:
                      'Open your writing desk, market wire, and community straight from your dock or home screen.',
                ),
                (
                  icon: Icons.devices_rounded,
                  title: 'Dedicated full-screen window',
                  subtitle:
                      'Distraction-free workspace without browser address bars or tab clutter.',
                ),
                (
                  icon: Icons.verified_user_outlined,
                  title: 'Synced across AlphaJournal',
                  subtitle:
                      'Your session, theme, and privacy preferences remain unified across every workspace.',
                ),
              ];

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (wide)
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          for (int i = 0; i < highlights.length; i++) ...<Widget>[
                            if (i > 0) UiGap.h(theme.spacing.sm),
                            Expanded(
                              child: UiCard(
                                variant: UiCardVariant.subtle,
                                padding: EdgeInsets.all(
                                  ctx.sp(theme.spacing.md),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Container(
                                      width: ctx.sz(34),
                                      height: ctx.sz(34),
                                      decoration: BoxDecoration(
                                        color: colors.surface,
                                        borderRadius: ctx.radius(
                                          theme.radii.md,
                                        ),
                                        border: Border.all(
                                          color: colors.border,
                                          width: theme.borders.hairline,
                                        ),
                                      ),
                                      child: Icon(
                                        highlights[i].icon,
                                        size: ctx.sz(18),
                                        color: colors.foreground,
                                      ),
                                    ),
                                    UiGap.v(theme.spacing.sm),
                                    Text(
                                      highlights[i].title,
                                      style: ctx.uiText.bodyStrong.copyWith(
                                        color: colors.foreground,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    SizedBox(height: ctx.sp(4)),
                                    Text(
                                      highlights[i].subtitle,
                                      style: ctx.uiText.caption.copyWith(
                                        color: colors.foregroundMuted,
                                        height: 1.45,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    )
                  else
                    UiCard(
                      variant: UiCardVariant.subtle,
                      padding: EdgeInsets.all(ctx.sp(theme.spacing.md)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          for (int i = 0; i < highlights.length; i++) ...<Widget>[
                            if (i > 0) UiDivider(spacing: theme.spacing.sm),
                            _InstallHighlightRow(
                              icon: highlights[i].icon,
                              title: highlights[i].title,
                              subtitle: highlights[i].subtitle,
                            ),
                          ],
                        ],
                      ),
                    ),
                  if (!installer.available && !installer.installed && kIsWeb) ...[
                    UiGap.v(theme.spacing.sm),
                    Text(
                      'iPhone or iPad: Safari → Share → Add to Home Screen. Desktop: check your browser’s Install app or Add to Dock menu.',
                      style: ctx.uiText.caption.copyWith(
                        color: colors.foregroundMuted,
                        height: 1.45,
                      ),
                    ),
                  ],
                  if (_message != null) ...[
                    UiGap.v(theme.spacing.sm),
                    UiCallout(title: 'Installation', message: _message!),
                  ],
                ],
              );
            },
          ),
          footer: LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints constraints) {
              final bool enlargedText =
                  MediaQuery.textScalerOf(ctx).scale(14.0) > 17.0;
              final bool wide = constraints.maxWidth >= 820 && !enlargedText;
              final bool stacked = constraints.maxWidth < 460 || enlargedText;
              final Widget notNowBtn = UiButton(
                label: 'Not now',
                variant: wide ? UiVariant.ghost : UiVariant.soft,
                rounded: false,
                expand: !wide,
                alignment: Alignment.center,
                onPressed: _busy
                    ? null
                    : () {
                        installer.dismiss();
                        Navigator.of(ctx).pop();
                      },
              );
              final Widget guideBtn = UiButton(
                label: 'Installation guide',
                variant: UiVariant.outline,
                rounded: false,
                expand: !wide,
                alignment: Alignment.center,
                onPressed: () => PublicationReader.open(ctx, 'install'),
              );
              final Widget? installBtn = installer.available
                  ? UiButton(
                      label: 'Install app',
                      variant: UiVariant.primary,
                      rounded: false,
                      expand: !wide,
                      alignment: Alignment.center,
                      loading: _busy,
                      onPressed: _busy ? null : _install,
                    )
                  : null;

              if (wide) {
                return Row(
                  children: <Widget>[
                    notNowBtn,
                    const Spacer(),
                    guideBtn,
                    if (installBtn != null) ...<Widget>[
                      SizedBox(width: ctx.sp(theme.spacing.sm)),
                      installBtn,
                    ],
                  ],
                );
              }

              if (stacked) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (installBtn != null) ...<Widget>[
                      installBtn,
                      SizedBox(height: ctx.sp(theme.spacing.xs)),
                    ],
                    Row(
                      children: <Widget>[
                        Expanded(child: notNowBtn),
                        SizedBox(width: ctx.sp(theme.spacing.xs) + 2),
                        Expanded(child: guideBtn),
                      ],
                    ),
                  ],
                );
              }

              return Row(
                children: <Widget>[
                  Expanded(child: notNowBtn),
                  SizedBox(width: ctx.sp(theme.spacing.sm)),
                  Expanded(child: guideBtn),
                  if (installBtn != null) ...<Widget>[
                    SizedBox(width: ctx.sp(theme.spacing.sm)),
                    Expanded(child: installBtn),
                  ],
                ],
              );
            },
          ),
        );
      }

      final content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(description, style: context.uiText.body),
          UiGap.v(theme.spacing.md),
          if (!installer.available && !installer.installed && kIsWeb)
            Text(
              'iPhone or iPad: Safari → Share → Add to Home Screen. Desktop: check your browser’s Install app or Add to Dock menu.',
              style: context.uiText.body,
            ),
          if (_message != null) ...[
            UiGap.v(theme.spacing.sm),
            UiCallout(title: 'Installation', message: _message!),
          ],
          UiGap.v(theme.spacing.md),
          actions,
        ],
      );
      return AppSettingsSectionBlock(
        title: 'AlphaJournal on your device',
        children: [UiCard(child: content)],
      );
    },
  );
}

class _InstallHighlightRow extends StatelessWidget {
  const _InstallHighlightRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: context.sz(18), color: colors.foreground),
        SizedBox(width: context.sp(theme.spacing.sm)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: context.uiText.bodyStrong.copyWith(
                  color: colors.foreground,
                ),
              ),
              SizedBox(height: context.sp(2)),
              Text(
                subtitle,
                style: context.uiText.caption.copyWith(
                  color: colors.foregroundMuted,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
