/// Native/VM implementation of fresh-launch detection.
///
/// On Android, iOS, macOS, Windows, and Linux, `main()` executes ONLY on a
/// cold/fresh launch (when the app was not already alive in OS Recents / recent
/// windows). Resuming from Recents fires `AppLifecycleState.resumed` without
/// re-running `main()`.
bool detectFreshLaunchForCurrentProcess() => true;

String? readWebNavigationType() => null;

bool hasReloadedWebForVersion(String versionKey) => false;

void markReloadedWebForVersion(String versionKey) {}
