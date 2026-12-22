import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'package:alphajournal/core/cache/fresh_launch_coordinator.dart';

import 'app_update_launcher.dart';
import 'app_update_models.dart';
import 'app_update_preferences.dart';
import 'app_update_prompt.dart';
import 'app_update_service.dart';

class AppUpdateCoordinator extends StatefulWidget {
  const AppUpdateCoordinator({
    super.key,
    required this.navigatorKey,
    required this.child,
    required this.enabled,
    this.service,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;
  final bool enabled;
  final AppUpdateService? service;

  @override
  State<AppUpdateCoordinator> createState() => _AppUpdateCoordinatorState();
}

class _AppUpdateCoordinatorState extends State<AppUpdateCoordinator>
    with WidgetsBindingObserver {
  bool _isChecking = false;
  bool _isShowingPrompt = false;
  bool _hasCompletedFreshLaunchCheck = false;

  AppUpdateService get _service => widget.service ?? AppUpdateService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.enabled) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _check(isInitialLaunch: true),
      );
    }
  }

  @override
  void didUpdateWidget(covariant AppUpdateCoordinator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.enabled && widget.enabled) {
      _check(isInitialLaunch: !_hasCompletedFreshLaunchCheck);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Resuming from OS Recents / recent windows uses the passive TTL check and
    // never triggers an unexpected auto-reload.
    if (widget.enabled && state == AppLifecycleState.resumed) {
      _check(isInitialLaunch: false);
    }
  }

  Future<void> _check({required bool isInitialLaunch}) async {
    if (!mounted || _isChecking || _isShowingPrompt) return;
    final bool isFreshLaunchCheck =
        isInitialLaunch &&
        !_hasCompletedFreshLaunchCheck &&
        FreshLaunchCoordinator.instance.isFreshLaunch;
    _isChecking = true;
    late final AppUpdateStatus status;
    try {
      status = await _service.check(force: isFreshLaunchCheck);
      if (isInitialLaunch) {
        _hasCompletedFreshLaunchCheck = true;
      }
    } finally {
      _isChecking = false;
    }
    if (!mounted || !status.checkedSuccessfully || !status.hasUpdate) {
      return;
    }

    // On Web fresh opens (not returning from recent windows / back-forward),
    // automatically refresh into the newly deployed web build once per version
    // so users always land on the latest UI without manual hard-refreshing.
    final String? latestDisplay = status.release?.latestDisplay;
    if (kIsWeb &&
        isFreshLaunchCheck &&
        latestDisplay != null &&
        FreshLaunchCoordinator.instance.shouldAutoReloadWebForVersion(
          latestDisplay,
        )) {
      FreshLaunchCoordinator.instance.markAutoReloadedWebForVersion(
        latestDisplay,
      );
      final bool reloaded = await installAppUpdate(
        status.release?.resolvedUpdateUri,
      );
      if (reloaded || !mounted) return;
    }

    final shouldPrompt = await AppUpdatePreferences.shouldPrompt(status);
    if (!mounted || !shouldPrompt) return;
    final promptContext = widget.navigatorKey.currentContext;
    if (promptContext == null || !promptContext.mounted) return;
    _isShowingPrompt = true;
    AppUpdatePromptResult? result;
    try {
      result = await showAppUpdatePrompt(promptContext, status);
    } finally {
      _isShowingPrompt = false;
    }
    if (result != AppUpdatePromptResult.updated) {
      await AppUpdatePreferences.skip(status);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
