import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
// Both unified libraries are required by the project UI contract.
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';

import 'app_update_models.dart';
import 'app_update_preferences.dart';
import 'app_update_prompt.dart';
import 'app_update_service.dart';

class AppReleaseVersionCard extends StatefulWidget {
  const AppReleaseVersionCard({super.key, this.service});

  final AppUpdateService? service;

  @override
  State<AppReleaseVersionCard> createState() => _AppReleaseVersionCardState();
}

class _AppReleaseVersionCardState extends State<AppReleaseVersionCard> {
  static final Uri _releasesUri = Uri.https(
    'github.com',
    '/NK2552003/TradeX/releases',
  );

  late Future<AppBuildIdentity> _identity = _service.currentIdentity();
  bool _isChecking = false;
  AppUpdateStatus? _lastStatus;

  AppUpdateService get _service => widget.service ?? AppUpdateService.instance;

  Future<void> _checkForUpdates() async {
    if (_isChecking) return;
    setState(() => _isChecking = true);
    late final AppUpdateStatus status;
    try {
      status = await _service.check(force: true);
    } finally {
      if (mounted) setState(() => _isChecking = false);
    }
    if (!mounted) return;
    setState(() => _lastStatus = status);
    if (!status.checkedSuccessfully) {
      UiToast.warning(
        context,
        title: 'Update check unavailable',
        message: 'Check your connection and try again.',
      );
      return;
    }
    if (!status.hasUpdate) {
      UiToast.success(
        context,
        title: 'AlphaJournal is up to date',
        message: 'Installed version ${status.current.displayVersion}.',
      );
      return;
    }
    final result = await showAppUpdatePrompt(context, status);
    if (result != AppUpdatePromptResult.updated) {
      await AppUpdatePreferences.skip(status);
    }
  }

  Future<void> _openReleases(AppBuildIdentity identity) async {
    final bool usePlayStore = identity.usesPlayStore;
    final uri = usePlayStore
        ? identity.playStoreUri
        : (_lastStatus?.releaseNotesUri ?? _releasesUri);
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      UiToast.warning(
        context,
        title: usePlayStore
            ? 'Could not open Google Play'
            : 'Could not open releases',
        message: usePlayStore
            ? 'Open Google Play and search for AlphaJournal to update.'
            : 'Visit github.com/NK2552003/TradeX/releases in your browser.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final spacing = context.ui.spacing;
    return UiCard(
      title: 'Application version',
      subtitle: 'Release channel, build identity, and update status',
      leading: const Icon(Icons.system_update_alt_outlined),
      child: FutureBuilder<AppBuildIdentity>(
        future: _identity,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const UiCallout(
              message: 'Reading application version…',
              intent: UiIntent.info,
            );
          }
          final identity = snapshot.data;
          if (identity == null) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const UiCallout(
                  title: 'Version unavailable',
                  message:
                      'AlphaJournal could not read this build identity on the current device.',
                  intent: UiIntent.warning,
                ),
                UiGap.v(spacing.sm),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: UiButton(
                    label: 'Retry',
                    variant: UiVariant.outline,
                    expandOnMobile: false,
                    onPressed: () =>
                        setState(() => _identity = _service.currentIdentity()),
                  ),
                ),
              ],
            );
          }
          final lastStatus = _lastStatus;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Wrap(
                spacing: context.sp(spacing.xs),
                runSpacing: context.sp(spacing.xs),
                children: <Widget>[
                  UiBadge(
                    label: identity.channelDisplay,
                    intent: identity.isPrerelease
                        ? UiIntent.warning
                        : UiIntent.success,
                    icon: identity.isPrerelease
                        ? Icons.science_outlined
                        : Icons.verified_outlined,
                  ),
                  if (lastStatus != null && lastStatus.checkedSuccessfully)
                    UiBadge(
                      label: lastStatus.hasUpdate
                          ? 'Update available (${lastStatus.release!.effectiveTag})'
                          : 'Up to date',
                      intent: lastStatus.hasUpdate
                          ? UiIntent.primary
                          : UiIntent.success,
                      variant: UiBadgeVariant.outline,
                    ),
                ],
              ),
              UiGap.v(spacing.sm),
              UiKeyValueTable(
                showShareBars: false,
                rows: <UiKeyValueRow>[
                  UiKeyValueRow(
                    label: 'Version',
                    value: identity.version.toString(),
                    emphasis: true,
                  ),
                  UiKeyValueRow(
                    label: 'Channel',
                    value: identity.channelDisplay,
                  ),
                  UiKeyValueRow(label: 'Build', value: identity.buildNumber),
                  UiKeyValueRow(label: 'Platform', value: identity.platform),
                  UiKeyValueRow(label: 'Package', value: identity.packageName),
                ],
              ),
              UiGap.v(spacing.md),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: context.sp(spacing.sm),
                runSpacing: context.sp(spacing.xs),
                children: <Widget>[
                  UiButton(
                    label: identity.usesPlayStore
                        ? 'Google Play'
                        : 'All releases',
                    leadingIcon: identity.usesPlayStore
                        ? Icons.shop_outlined
                        : Icons.open_in_new_rounded,
                    variant: UiVariant.ghost,
                    expandOnMobile: false,
                    onPressed: () => _openReleases(identity),
                  ),
                  UiButton(
                    label: 'Check for updates',
                    leadingIcon: Icons.refresh_rounded,
                    variant: UiVariant.outline,
                    loading: _isChecking,
                    loadingLabel: 'Checking…',
                    expandOnMobile: false,
                    onPressed: _checkForUpdates,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
