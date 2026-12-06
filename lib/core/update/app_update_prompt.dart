import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
// Both unified libraries are required by the project UI contract.
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';

import 'app_update_launcher.dart';
import 'app_update_models.dart';

enum AppUpdatePromptResult { updated, later }

Future<AppUpdatePromptResult?> showAppUpdatePrompt(
  BuildContext context,
  AppUpdateStatus status,
) {
  return UiDialog.show<AppUpdatePromptResult>(
    context,
    maxWidth: 540,
    dismissible: !status.isRequired,
    blurBackdrop: true,
    child: PopScope(
      canPop: !status.isRequired,
      child: _AppUpdateDialog(status: status),
    ),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({required this.status});

  final AppUpdateStatus status;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _isLaunching = false;
  String? _launchingDownload;

  bool get _usesPlayStore => !kIsWeb && widget.status.current.usesPlayStore;
  bool get _usesAppStore => !kIsWeb && widget.status.current.usesAppStore;
  bool get _usesMobileStore => _usesPlayStore || _usesAppStore;

  Uri? _resolvedTargetUri(Uri? overrideUri) {
    if (overrideUri != null) return overrideUri;
    if (_usesPlayStore) {
      final updateUri = widget.status.release?.updateUri;
      if (updateUri != null && updateUri.host == 'play.google.com') {
        return updateUri;
      }
      return widget.status.current.playStoreUri;
    }
    if (_usesAppStore) {
      final updateUri = widget.status.release?.updateUri;
      if (updateUri != null &&
          (updateUri.host == 'apps.apple.com' ||
              updateUri.host.endsWith('.apple.com'))) {
        return updateUri;
      }
      return widget.status.current.appStoreUri;
    }
    return widget.status.release?.resolvedUpdateUri;
  }

  Future<void> _update({Uri? overrideUri, String? downloadId}) async {
    if (_isLaunching) return;
    setState(() {
      _isLaunching = true;
      _launchingDownload = downloadId;
    });
    final targetUri = _resolvedTargetUri(overrideUri);
    bool opened = false;
    try {
      opened = await installAppUpdate(targetUri);
    } catch (_) {
      opened = false;
    }
    if (!mounted) return;
    if (!opened) {
      setState(() {
        _isLaunching = false;
        _launchingDownload = null;
      });
      UiToast.error(
        context,
        title: _usesPlayStore
            ? 'Could not open Google Play'
            : (_usesAppStore
                  ? 'Could not open the App Store'
                  : 'Could not start the update'),
        message: _usesPlayStore
            ? 'Open Google Play and search for AlphaJournal to install the update.'
            : (_usesAppStore
                  ? 'Open the App Store and search for AlphaJournal to install the update.'
                  : 'Open the AlphaJournal Releases page to download the build.'),
      );
      return;
    }
    if (!widget.status.isRequired && !kIsWeb) {
      Navigator.of(context).pop(AppUpdatePromptResult.updated);
    } else if (mounted) {
      setState(() {
        _isLaunching = false;
        _launchingDownload = null;
      });
    }
  }

  Future<void> _openExternalUri(Uri? uri, String errorTitle) async {
    if (uri == null) return;
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      UiToast.error(context, title: errorTitle);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final release = status.release!;
    final required = status.isRequired;
    final spacing = context.ui.spacing;
    final bool usePlayStore = _usesPlayStore;
    final bool useAppStore = _usesAppStore;
    final bool useStore = _usesMobileStore;
    final primaryDownload = !kIsWeb && !useStore
        ? release.primaryDownload
        : null;
    final alternateDownloads = !kIsWeb && !useStore
        ? release.downloads
              .where((item) => item.filename != primaryDownload?.filename)
              .toList(growable: false)
        : const <AppReleaseDownload>[];

    final primaryLabel = kIsWeb
        ? 'Reload latest version'
        : (usePlayStore
              ? 'Update on Google Play'
              : (useAppStore
                    ? 'Update on App Store'
                    : (primaryDownload != null
                          ? 'Download ${primaryDownload.format.toUpperCase()}'
                          : 'Update now')));

    return UiDialog(
      title: required ? 'AlphaJournal update required' : 'Update available',
      description: required
          ? 'This build is no longer supported. Update before continuing.'
          : 'A newer AlphaJournal build (${release.effectiveTag}) is ready for this device.',
      icon: required ? Icons.system_security_update_warning : Icons.update,
      intent: required ? UiIntent.warning : UiIntent.primary,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: context.sp(spacing.xs),
            runSpacing: context.sp(spacing.xs),
            children: <Widget>[
              UiBadge(
                label: release.effectiveTag,
                intent: UiIntent.primary,
                icon: Icons.sell_outlined,
              ),
              UiBadge(
                label: release.effectiveChannel.toUpperCase(),
                intent: release.effectiveIsPrerelease
                    ? UiIntent.warning
                    : UiIntent.success,
              ),
              if (primaryDownload != null &&
                  primaryDownload.formattedSize.isNotEmpty)
                UiBadge(
                  label: primaryDownload.formattedSize,
                  intent: UiIntent.neutral,
                  variant: UiBadgeVariant.outline,
                ),
            ],
          ),
          UiGap.v(spacing.md),
          UiCallout(
            title: required ? 'Required for security and compatibility' : null,
            message: release.summary.isEmpty
                ? 'Install the latest release for fixes and improvements.'
                : release.summary,
            intent: required ? UiIntent.warning : UiIntent.info,
          ),
          UiGap.v(spacing.md),
          UiKeyValueTable(
            showShareBars: false,
            rows: <UiKeyValueRow>[
              UiKeyValueRow(
                label: 'Installed',
                value: status.current.displayVersion,
              ),
              UiKeyValueRow(
                label: 'Latest',
                value: release.latestDisplay,
                intent: UiIntent.primary,
                emphasis: true,
              ),
              UiKeyValueRow(
                label: 'Channel',
                value: release.effectiveChannel.toUpperCase(),
              ),
              UiKeyValueRow(label: 'Platform', value: status.current.platform),
            ],
          ),
          if (release.changes.isNotEmpty) ...<Widget>[
            UiGap.v(spacing.md),
            Text("What's new", style: context.uiText.bodyStrong),
            UiGap.v(spacing.xs),
            for (final change in release.changes.take(5))
              Padding(
                padding: EdgeInsets.only(bottom: context.sp(spacing.xs)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('• ', style: context.uiText.bodyStrong),
                    Expanded(
                      child: Text(change, style: context.uiText.caption),
                    ),
                  ],
                ),
              ),
          ],
          if (alternateDownloads.isNotEmpty) ...<Widget>[
            UiGap.v(spacing.md),
            Text('Other packages for this platform', style: context.uiText.bodyStrong),
            UiGap.v(spacing.xs),
            Wrap(
              spacing: context.sp(spacing.xs),
              runSpacing: context.sp(spacing.xs),
              children: <Widget>[
                for (final download in alternateDownloads)
                  UiButton(
                    label: download.shortLabel,
                    variant: UiVariant.outline,
                    size: UiSize.sm,
                    leadingIcon: Icons.download_outlined,
                    loading: _launchingDownload == download.filename,
                    expandOnMobile: false,
                    onPressed: _isLaunching
                        ? null
                        : () => _update(
                            overrideUri: download.downloadUri,
                            downloadId: download.filename,
                          ),
                  ),
              ],
            ),
          ],
          if (!kIsWeb &&
              !useStore &&
              (release.hasUnsignedDownloads || release.effectiveIsPrerelease)) ...<Widget>[
            UiGap.v(spacing.md),
            const UiCallout(
              title: 'Beta / unsigned installer note',
              message:
                  'Beta desktop and Android packages may trigger OS security prompts until store signing is enabled. Verify downloads against SHA256SUMS.txt before installing.',
              intent: UiIntent.warning,
            ),
          ],
          if (status.releaseNotesUri != null ||
              (status.checksumsUri != null && !kIsWeb && !useStore)) ...<Widget>[
            UiGap.v(spacing.sm),
            Wrap(
              spacing: context.sp(spacing.xs),
              runSpacing: context.sp(spacing.xs),
              children: <Widget>[
                if (status.releaseNotesUri != null)
                  UiButton(
                    label: 'View release notes',
                    variant: UiVariant.ghost,
                    size: UiSize.sm,
                    leadingIcon: Icons.article_outlined,
                    expandOnMobile: false,
                    onPressed: () => _openExternalUri(
                      status.releaseNotesUri,
                      'Release notes could not be opened',
                    ),
                  ),
                if (status.checksumsUri != null && !kIsWeb && !usePlayStore)
                  UiButton(
                    label: 'SHA-256 checksums',
                    variant: UiVariant.ghost,
                    size: UiSize.sm,
                    leadingIcon: Icons.verified_user_outlined,
                    expandOnMobile: false,
                    onPressed: () => _openExternalUri(
                      status.checksumsUri,
                      'Checksums file could not be opened',
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
      actions: <Widget>[
        if (!required)
          UiButton(
            label: 'Later',
            variant: UiVariant.outline,
            expandOnMobile: false,
            onPressed: () =>
                Navigator.of(context).pop(AppUpdatePromptResult.later),
          ),
        UiButton(
          label: primaryLabel,
          leadingIcon: kIsWeb
              ? Icons.refresh_rounded
              : Icons.system_update_alt_rounded,
          loading: _isLaunching && _launchingDownload == null,
          loadingLabel: 'Opening update…',
          expandOnMobile: false,
          onPressed: _isLaunching ? null : _update,
        ),
      ],
    );
  }
}
