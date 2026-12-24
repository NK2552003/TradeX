import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/features/auth/widgets/auth_carousel_panel.dart';
import 'private_message_service.dart';
import 'screen_privacy_shield.dart';

typedef PrivateMessagingStatusCheck =
    Future<({bool unlocked, bool hasIdentity})> Function();
typedef PrivateMessagingUnlockAction = Future<void> Function(String passphrase);

/// Keeps private screens closed until their account's encryption key is ready.
class PrivateMessagingGate extends StatefulWidget {
  const PrivateMessagingGate({
    super.key,
    required this.builder,
    this.onLogout,
    this.onExit,
    this.onUnlocked,
    this.checkStatus,
    this.unlockWithPassphrase,
    this.resetWithPassphrase,
  });

  final WidgetBuilder builder;
  final VoidCallback? onLogout;

  /// Optional non-destructive back/exit callback that leaves this gated
  /// surface (e.g. returns to Community/Workspace or closes a sheet) WITHOUT
  /// unlocking the gate or signing out of the entire app.
  final VoidCallback? onExit;
  final VoidCallback? onUnlocked;
  final PrivateMessagingStatusCheck? checkStatus;
  final PrivateMessagingUnlockAction? unlockWithPassphrase;
  final PrivateMessagingUnlockAction? resetWithPassphrase;

  @override
  State<PrivateMessagingGate> createState() => _PrivateMessagingGateState();
}

class _PrivateMessagingGateState extends State<PrivateMessagingGate> {
  final TextEditingController _passphraseController = TextEditingController();
  final TextEditingController _confirmationController = TextEditingController();
  final TextEditingController _resetPassphraseController =
      TextEditingController();
  final TextEditingController _resetConfirmationController =
      TextEditingController();

  bool _ready = false;
  bool _initializing = true;
  bool _loading = true;
  bool _exists = false;
  bool _checkFailed = false;
  bool _resetMode = false;
  bool _confirmResetLoss = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(ScreenPrivacyShield.acquire());
    if (widget.checkStatus == null) {
      PrivateMessageService.instance.unlockRevision.addListener(
        _onUnlockRevisionChanged,
      );
    }
    final fastUnlocked =
        widget.checkStatus == null &&
        PrivateMessageService.instance.isLocallyUnlockedFast;
    if (fastUnlocked) {
      _ready = true;
      _exists = true;
      _initializing = false;
      _loading = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _ready) widget.onUnlocked?.call();
      });
      _verifySilentlyInBackground();
    } else {
      _check(initial: true);
    }
  }

  void _onUnlockRevisionChanged() {
    if (!mounted || widget.checkStatus != null) return;
    final bool unlockedNow =
        PrivateMessageService.instance.isLocallyUnlockedFast;
    if (_ready && !unlockedNow) {
      setState(() {
        _ready = false;
        _initializing = false;
        _loading = false;
      });
      _check();
    } else if (!_ready && unlockedNow && !_loading) {
      setState(() {
        _ready = true;
        _exists = true;
        _checkFailed = false;
        _initializing = false;
        _loading = false;
        _error = '';
      });
      widget.onUnlocked?.call();
    }
  }

  Future<void> _verifySilentlyInBackground() async {
    try {
      if (!SupabaseConfig.isConfigured) return;
      final status = await PrivateMessageService.instance.checkStatus();
      if (!mounted) return;
      if (!status.unlocked) {
        setState(() {
          _ready = false;
          _exists = status.hasIdentity;
          _checkFailed = false;
          _initializing = false;
          _loading = false;
        });
      }
    } catch (_) {
      // Keep already-verified local identity active on transient network blips.
    }
  }

  @override
  void dispose() {
    unawaited(ScreenPrivacyShield.release());
    if (widget.checkStatus == null) {
      PrivateMessageService.instance.unlockRevision.removeListener(
        _onUnlockRevisionChanged,
      );
    }
    _passphraseController.dispose();
    _confirmationController.dispose();
    _resetPassphraseController.dispose();
    _resetConfirmationController.dispose();
    super.dispose();
  }

  String _describeError(Object error) {
    if (error is StateError) {
      return error.message.toString();
    }
    if (error is UnsupportedError) {
      return 'Secure browser storage requires HTTPS (or localhost). Open AlphaJournal over HTTPS to unlock private messaging.';
    }
    if (error is AuthException) {
      return error.message;
    }
    if (error is PostgrestException) {
      final code = error.code;
      if (code == '42P01' || code == 'PGRST205') {
        return 'Encrypted messaging tables are not deployed on the backend yet. Run the database migration and retry.';
      }
      if (code == '42501') {
        return 'Your session does not have permission to access encrypted storage. Try signing out and back in.';
      }
      return 'Could not reach encrypted storage (${code ?? 'database error'}). Check your connection and retry.';
    }
    return 'Encrypted storage is unavailable. Check your connection and try again.';
  }

  Future<void> _check({bool initial = false}) async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = '';
        if (!initial) {
          _checkFailed = false;
        }
      });
    }
    try {
      final statusCheck = widget.checkStatus;
      if (statusCheck == null && !SupabaseConfig.isConfigured) {
        if (mounted) {
          setState(() {
            _ready = true;
            _exists = false;
            _checkFailed = false;
            _initializing = false;
          });
        }
        return;
      }

      final status = await (statusCheck != null
          ? statusCheck()
          : PrivateMessageService.instance.checkStatus());

      if (mounted) {
        final bool becameReady = !_ready && status.unlocked;
        setState(() {
          _ready = status.unlocked;
          _exists = status.hasIdentity;
          _checkFailed = false;
          _initializing = false;
        });
        if (becameReady) {
          widget.onUnlocked?.call();
        }
      }
    } catch (error, stackTrace) {
      debugPrint(
        '[PrivateMessagingGate] Status check failed: $error\n$stackTrace',
      );
      if (mounted) {
        setState(() {
          _checkFailed = true;
          _initializing = false;
          _error = _describeError(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _unlock() async {
    if (_loading || _checkFailed) return;
    final passphrase = _passphraseController.text;
    final confirmation = _confirmationController.text;

    if (!_exists && passphrase.trim().length < 16) {
      setState(
        () => _error =
            'Choose a recovery passphrase of at least 16 characters and save it in your password manager.',
      );
      return;
    }
    if (!_exists && passphrase != confirmation) {
      setState(() => _error = 'The passphrases do not match.');
      return;
    }
    if (_exists && passphrase.isEmpty) {
      setState(() => _error = 'Please enter your recovery passphrase.');
      return;
    }

    setState(() {
      _loading = true;
      _error = '';
    });

    try {
      final action = widget.unlockWithPassphrase;
      if (action != null) {
        await action(passphrase);
      } else {
        await PrivateMessageService.instance.unlock(passphrase);
        if (!PrivateMessageService.instance.isLocallyUnlockedFast) {
          throw StateError(
            'Unable to verify your encryption key. Please try again.',
          );
        }
      }
      if (mounted) {
        _passphraseController.clear();
        _confirmationController.clear();
        setState(() {
          _ready = true;
          _exists = true;
          _resetMode = false;
          _confirmResetLoss = false;
          _error = '';
        });
        widget.onUnlocked?.call();
      }
    } catch (error, stackTrace) {
      debugPrint('[PrivateMessagingGate] Unlock failed: $error\n$stackTrace');
      if (mounted) {
        setState(() {
          _ready = false;
          _error = error is StateError
              ? error.message.toString()
              : _describeError(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _enterResetMode() {
    setState(() {
      _resetMode = true;
      _confirmResetLoss = false;
      _error = '';
      _resetPassphraseController.clear();
      _resetConfirmationController.clear();
    });
  }

  void _exitResetMode() {
    setState(() {
      _resetMode = false;
      _confirmResetLoss = false;
      _error = '';
      _resetPassphraseController.clear();
      _resetConfirmationController.clear();
    });
  }

  Future<void> _resetPasskey() async {
    if (_loading || _checkFailed) return;
    final passphrase = _resetPassphraseController.text;
    final confirmation = _resetConfirmationController.text;

    if (passphrase.trim().length < 16) {
      setState(
        () => _error =
            'Choose a new recovery passphrase of at least 16 characters and save it in your password manager.',
      );
      return;
    }
    if (passphrase != confirmation) {
      setState(() => _error = 'The new passphrases do not match.');
      return;
    }
    if (!_confirmResetLoss) {
      setState(
        () => _error =
            'Please confirm that you understand earlier encrypted messages and AI history cannot be recovered.',
      );
      return;
    }

    setState(() {
      _loading = true;
      _error = '';
    });

    try {
      final resetAction = widget.resetWithPassphrase;
      if (resetAction != null) {
        await resetAction(passphrase);
      } else {
        await PrivateMessageService.instance.resetIdentity(passphrase);
        if (!PrivateMessageService.instance.isLocallyUnlockedFast) {
          throw StateError(
            'Unable to verify your new encryption key. Please try again.',
          );
        }
      }
      if (mounted) {
        _passphraseController.clear();
        _confirmationController.clear();
        _resetPassphraseController.clear();
        _resetConfirmationController.clear();
        setState(() {
          _ready = true;
          _exists = true;
          _resetMode = false;
          _confirmResetLoss = false;
          _error = '';
        });
        widget.onUnlocked?.call();
      }
    } catch (error, stackTrace) {
      debugPrint(
        '[PrivateMessagingGate] Passkey reset failed: $error\n$stackTrace',
      );
      if (mounted) {
        setState(() {
          _ready = false;
          _error = error is StateError
              ? error.message.toString()
              : _describeError(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.builder(context);

    final theme = context.ui;
    final colors = theme.colors;
    final responsive = context.uiRes;
    final bool showSidePanel = responsive.width >= 900;
    final double maxWidth = showSidePanel ? context.sz(940) : context.sz(440);

    return Scaffold(
      backgroundColor: colors.background,
      body: AlphaThreadBackdrop.auth(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: AppDockSafePadding(
                        basePadding: EdgeInsets.symmetric(
                          horizontal: constraints.maxWidth < 360
                              ? context.sp(theme.spacing.sm)
                              : context.sp(theme.spacing.md),
                          vertical: context.sp(theme.spacing.xl),
                        ),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxWidth),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              UiCard(
                                variant: UiCardVariant.surface,
                                child: IntrinsicHeight(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: <Widget>[
                                      Expanded(
                                        child: Padding(
                                          padding: EdgeInsets.all(
                                            context.sp(
                                              constraints.maxWidth < 360
                                                  ? theme.spacing.md
                                                  : (responsive.isMobile
                                                        ? theme.spacing.lg
                                                        : theme.spacing.xl),
                                            ),
                                          ),
                                          child: Center(
                                            child: _buildFormColumn(
                                              context,
                                              isMobile: responsive.isMobile,
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (showSidePanel)
                                        Expanded(
                                          child: SizedBox(
                                            height: 640,
                                            child: Container(
                                              decoration: BoxDecoration(
                                                border: Border(
                                                  left: BorderSide(
                                                    color: colors.border,
                                                    width:
                                                        theme.borders.hairline,
                                                  ),
                                                ),
                                              ),
                                              child: const AuthCarouselPanel(),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              SizedBox(height: context.sp(theme.spacing.md)),
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: constraints.maxWidth < 360
                                      ? context.sp(theme.spacing.sm)
                                      : context.sp(theme.spacing.md),
                                ),
                                child: Text(
                                  'End-to-end encrypted with X25519 & AES-256-GCM. Private keys stay on your device.',
                                  textAlign: TextAlign.center,
                                  style: context.uiText.caption.copyWith(
                                    color: colors.foregroundSubtle,
                                    fontSize: context.fs(11.5),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, {required bool isMobile}) {
    final theme = context.ui;
    final String badgeLabel = _initializing
        ? 'VERIFYING'
        : _checkFailed
        ? 'CONNECTION ISSUE'
        : _resetMode
        ? 'RESET PASSKEY'
        : _exists
        ? 'DEVICE UNLOCK'
        : 'FIRST-TIME SETUP';
    final UiIntent badgeIntent = _checkFailed
        ? UiIntent.danger
        : _resetMode
        ? UiIntent.warning
        : _exists
        ? UiIntent.info
        : UiIntent.primary;

    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: context.sp(theme.spacing.sm),
      runSpacing: context.sp(theme.spacing.sm),
      children: <Widget>[
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const AppLogoMark(size: 20),
            if (!isMobile) ...<Widget>[
              SizedBox(width: context.sp(theme.spacing.xs)),
              Text(
                'AlphaJournal',
                style: context.uiText.bodyStrong.copyWith(
                  fontSize: context.fs(16),
                  letterSpacing: -0.2,
                ),
              ),
            ],
          ],
        ),
        UiBadge(
          label: badgeLabel,
          intent: badgeIntent,
          variant: UiBadgeVariant.soft,
          size: UiSize.sm,
        ),
      ],
    );
  }

  Widget _buildFormColumn(BuildContext context, {required bool isMobile}) {
    final theme = context.ui;
    final colors = theme.colors;

    if (_initializing) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _buildHeader(context, isMobile: isMobile),
          SizedBox(height: context.sp(theme.spacing.xl)),
          Text(
            'Private messaging',
            textAlign: TextAlign.center,
            style: context.uiText.display.copyWith(
              fontSize: context.fs(28.0),
              fontWeight: FontWeight.w600,
              letterSpacing: -0.5,
            ),
          ),
          SizedBox(height: context.sp(theme.spacing.xxs)),
          Text(
            'Checking your encrypted messaging identity…',
            textAlign: TextAlign.center,
            style: context.uiText.body.copyWith(
              color: colors.foregroundMuted,
              fontSize: context.fs(13.5),
            ),
          ),
          SizedBox(height: context.sp(theme.spacing.xl)),
          UiSkeleton.text(lines: 2, spacing: 10),
          SizedBox(height: context.sp(theme.spacing.lg)),
          const UiSkeleton(height: 44),
          SizedBox(height: context.sp(theme.spacing.md)),
          const UiSkeleton(height: 44),
        ],
      );
    }

    final int trimmedLength = _passphraseController.text.trim().length;
    final bool hasConfirmationMismatch =
        !_exists &&
        _confirmationController.text.isNotEmpty &&
        _passphraseController.text != _confirmationController.text;
    final int resetTrimmedLength = _resetPassphraseController.text
        .trim()
        .length;
    final bool hasResetConfirmationMismatch =
        _resetMode &&
        _resetConfirmationController.text.isNotEmpty &&
        _resetPassphraseController.text != _resetConfirmationController.text;

    final String heading = _checkFailed
        ? 'Encrypted storage unavailable'
        : _resetMode
        ? 'Reset encryption passkey'
        : _exists
        ? 'Unlock private messages'
        : 'Secure private messaging';
    final String subtitle = _checkFailed
        ? 'We could not check your encryption identity right now.'
        : _resetMode
        ? 'Create a fresh recovery passphrase to regain access to private messages and your encrypted AI assistant workspace.'
        : _exists
        ? 'Enter your account password (or legacy recovery passphrase) to unlock private messages and encrypted AI workspace history on this device.'
        : 'Set a recovery passphrase to protect your direct messages and AI workspace.';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _buildHeader(context, isMobile: isMobile),
        SizedBox(height: context.sp(theme.spacing.xl)),
        Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Text(
              heading,
              textAlign: TextAlign.center,
              style: context.uiText.display.copyWith(
                fontSize: context.fs(28.0),
                fontWeight: FontWeight.w600,
                letterSpacing: -0.5,
              ),
            ),
            SizedBox(height: context.sp(theme.spacing.xxs)),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: context.uiText.body.copyWith(
                color: colors.foregroundMuted,
                fontSize: context.fs(13.5),
              ),
            ),
          ],
        ),
        SizedBox(height: context.sp(theme.spacing.lg)),
        if (_error.isNotEmpty) ...<Widget>[
          UiCallout(
            title: 'Unable to continue',
            message: _error,
            intent: UiIntent.danger,
          ),
          SizedBox(height: context.sp(theme.spacing.md)),
        ],
        if (_checkFailed) ...<Widget>[
          UiCallout(
            title: 'What you can try',
            message:
                'Verify your internet connection, ensure you are on HTTPS, or retry the check below. If the problem persists, sign out and back in.',
            intent: UiIntent.info,
            icon: Icons.wifi_tethering_error_rounded,
          ),
          SizedBox(height: context.sp(theme.spacing.lg)),
          UiButton(
            label: _loading ? 'Retrying…' : 'Retry connection',
            leadingIcon: Icons.refresh_rounded,
            variant: UiVariant.primary,
            intent: UiIntent.primary,
            size: UiSize.lg,
            expand: true,
            loading: _loading,
            onPressed: _loading ? null : () => _check(),
          ),
          if (widget.onExit != null) ...<Widget>[
            SizedBox(height: context.sp(theme.spacing.md)),
            UiButton(
              label: 'Back to workspace',
              leadingIcon: Icons.arrow_back_rounded,
              variant: UiVariant.outline,
              intent: UiIntent.neutral,
              size: UiSize.lg,
              expand: true,
              onPressed: _loading ? null : widget.onExit,
            ),
          ],
          if (widget.onLogout != null) ...<Widget>[
            SizedBox(height: context.sp(theme.spacing.md)),
            UiButton(
              label: 'Sign out',
              leadingIcon: Icons.logout_rounded,
              variant: UiVariant.outline,
              intent: UiIntent.neutral,
              size: UiSize.lg,
              expand: true,
              onPressed: _loading ? null : widget.onLogout,
            ),
          ],
        ] else if (_resetMode) ...<Widget>[
          const UiCallout(
            title: 'Previous encrypted history cannot be recovered',
            message:
                'Resetting generates a new encryption key for your account. Older encrypted messages and encrypted AI workspace history sealed with your previous passkey will become unreadable, while all new messages and AI chats will use your new passkey.',
            intent: UiIntent.warning,
            icon: Icons.warning_amber_rounded,
          ),
          SizedBox(height: context.sp(theme.spacing.lg)),
          UiField(
            label: 'New recovery passphrase',
            required: true,
            helper: '${resetTrimmedLength.clamp(0, 16)}/16 minimum characters',
            child: UiPasswordField(
              key: const ValueKey<String>(
                'private-messaging-reset-passphrase-field',
              ),
              controller: _resetPassphraseController,
              hintText: 'At least 16 characters',
              showStrength: true,
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() {
                if (_error.isNotEmpty) _error = '';
              }),
            ),
          ),
          SizedBox(height: context.sp(theme.spacing.md)),
          UiField(
            label: 'Confirm new recovery passphrase',
            required: true,
            error: hasResetConfirmationMismatch
                ? 'Passphrases do not match'
                : null,
            child: UiPasswordField(
              key: const ValueKey<String>(
                'private-messaging-reset-confirm-field',
              ),
              controller: _resetConfirmationController,
              hintText: 'Re-enter new recovery passphrase',
              showStrength: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _resetPasskey(),
              onChanged: (_) => setState(() {
                if (_error.isNotEmpty) _error = '';
              }),
            ),
          ),
          SizedBox(height: context.sp(theme.spacing.md)),
          UiCheckbox(
            key: const ValueKey<String>('private-messaging-reset-ack-checkbox'),
            value: _confirmResetLoss,
            label:
                'I understand earlier encrypted messages and AI history cannot be recovered after resetting.',
            semanticLabel:
                'Confirm understanding that earlier encrypted messages and AI history cannot be recovered',
            intent: UiIntent.warning,
            onChanged: _loading
                ? null
                : (v) => setState(() {
                    _confirmResetLoss = v;
                    if (_error.isNotEmpty) _error = '';
                  }),
          ),
          SizedBox(height: context.sp(theme.spacing.lg)),
          UiButton(
            key: const ValueKey<String>('private-messaging-reset-submit-button'),
            label: _loading ? 'Resetting passkey…' : 'Reset passkey & unlock',
            leadingIcon: Icons.lock_reset_rounded,
            variant: UiVariant.primary,
            intent: UiIntent.danger,
            size: UiSize.lg,
            expand: true,
            loading: _loading,
            onPressed: _loading ? null : _resetPasskey,
          ),
          SizedBox(height: context.sp(theme.spacing.sm)),
          UiButton(
            key: const ValueKey<String>('private-messaging-reset-cancel-button'),
            label: 'Back to unlock',
            leadingIcon: Icons.arrow_back_rounded,
            variant: UiVariant.outline,
            intent: UiIntent.neutral,
            size: UiSize.md,
            expand: true,
            onPressed: _loading ? null : _exitResetMode,
          ),
        ] else ...<Widget>[
          UiCallout(
            title: _exists
                ? 'Restore on this device'
                : 'Your recovery passphrase',
            message: _exists
                ? 'Signed-in password accounts unlock automatically. If you signed in with Google or changed devices, enter your AlphaJournal password (or legacy recovery passphrase) once.'
                : 'Choose a unique passphrase of at least 16 characters and save it in a password manager. We cannot recover a forgotten passphrase without resetting your encryption key. New messages and AI workspace saves are encrypted before upload; AI replies still read prompts server-side.',
            intent: UiIntent.info,
            icon: Icons.lock_outline_rounded,
          ),
          SizedBox(height: context.sp(theme.spacing.lg)),
          UiField(
            label: 'Recovery passphrase',
            required: true,
            helper: !_exists
                ? '${trimmedLength.clamp(0, 16)}/16 minimum characters'
                : null,
            child: UiPasswordField(
              controller: _passphraseController,
              hintText: _exists
                  ? 'Enter recovery passphrase'
                  : 'At least 16 characters',
              showStrength: !_exists,
              textInputAction: _exists
                  ? TextInputAction.done
                  : TextInputAction.next,
              onSubmitted: _exists ? (_) => _unlock() : null,
              onChanged: (_) => setState(() {
                if (_error.isNotEmpty) _error = '';
              }),
            ),
          ),
          if (!_exists) ...<Widget>[
            SizedBox(height: context.sp(theme.spacing.md)),
            UiField(
              label: 'Confirm recovery passphrase',
              required: true,
              error: hasConfirmationMismatch
                  ? 'Passphrases do not match'
                  : null,
              child: UiPasswordField(
                controller: _confirmationController,
                hintText: 'Re-enter recovery passphrase',
                showStrength: false,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _unlock(),
                onChanged: (_) => setState(() {
                  if (_error.isNotEmpty) _error = '';
                }),
              ),
            ),
          ],
          SizedBox(height: context.sp(theme.spacing.lg)),
          UiButton(
            label: _loading
                ? (_exists ? 'Unlocking…' : 'Creating identity…')
                : (_exists ? 'Unlock history' : 'Create encrypted identity'),
            leadingIcon: _exists
                ? Icons.lock_open_rounded
                : Icons.enhanced_encryption_outlined,
            variant: UiVariant.primary,
            intent: UiIntent.primary,
            size: UiSize.lg,
            expand: true,
            loading: _loading,
            onPressed: _loading ? null : _unlock,
          ),
          if (_exists) ...<Widget>[
            SizedBox(height: context.sp(theme.spacing.sm)),
            UiButton(
              key: const ValueKey<String>(
                'private-messaging-open-reset-button',
              ),
              label: 'Forgot passkey? Reset encryption',
              leadingIcon: Icons.lock_reset_rounded,
              variant: UiVariant.ghost,
              intent: UiIntent.warning,
              size: UiSize.md,
              expand: true,
              alignment: Alignment.center,
              onPressed: _loading ? null : _enterResetMode,
            ),
          ],
          UiDivider(label: 'Need another option?', spacing: theme.spacing.lg),
          Row(
            children: <Widget>[
              Expanded(
                child: UiButton(
                  label: 'Refresh status',
                  leadingIcon: Icons.refresh_rounded,
                  variant: UiVariant.outline,
                  intent: UiIntent.neutral,
                  size: UiSize.md,
                  expand: true,
                  onPressed: _loading ? null : () => _check(),
                ),
              ),
              if (widget.onExit != null) ...<Widget>[
                SizedBox(width: context.sp(theme.spacing.sm)),
                Expanded(
                  child: UiButton(
                    label: 'Back',
                    leadingIcon: Icons.arrow_back_rounded,
                    variant: UiVariant.outline,
                    intent: UiIntent.neutral,
                    size: UiSize.md,
                    expand: true,
                    onPressed: _loading ? null : widget.onExit,
                  ),
                ),
              ] else if (widget.onLogout != null) ...<Widget>[
                SizedBox(width: context.sp(theme.spacing.sm)),
                Expanded(
                  child: UiButton(
                    label: 'Sign out',
                    leadingIcon: Icons.logout_rounded,
                    variant: UiVariant.outline,
                    intent: UiIntent.neutral,
                    size: UiSize.md,
                    expand: true,
                    onPressed: _loading ? null : widget.onLogout,
                  ),
                ),
              ],
            ],
          ),
          if (widget.onExit != null && widget.onLogout != null) ...<Widget>[
            SizedBox(height: context.sp(theme.spacing.sm)),
            UiButton(
              key: const ValueKey<String>('private-messaging-sign-out-button'),
              label: 'Sign out',
              leadingIcon: Icons.logout_rounded,
              variant: UiVariant.ghost,
              intent: UiIntent.neutral,
              size: UiSize.sm,
              expand: true,
              alignment: Alignment.center,
              onPressed: _loading ? null : widget.onLogout,
            ),
          ],
        ],
      ],
    );
  }
}
