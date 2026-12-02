import 'dart:async';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/security/private_messaging_gate.dart';

import '../data/copilot_controller.dart';
import 'copilot_screen.dart';

class CopilotSheet {
  static Future<void> show(
    BuildContext context, {
    required CopilotController repository,
    String? initialPrompt,
    bool autoSendInitialPrompt = false,
    Widget? contextCard,
    String? contextTitle,
    String? contextSubtitle,
    IconData? contextIcon,
    AppLinkRef? contextRef,
    ValueChanged<AppLinkRef>? onOpenRef,
    VoidCallback? onOpenFullScreen,
  }) {
    if (!repository.generating) repository.newConversation();
    return UiDrawer.show<void>(
      context,
      title: contextTitle ?? 'Copilot',
      width: 600,
      fromRight: true,
      scrollable: false,
      contentPadding: EdgeInsets.zero,
      footer: onOpenFullScreen == null
          ? null
          : Builder(
              builder: (context) => UiButton(
                label: 'Open workspace',
                variant: UiVariant.ghost,
                onPressed: () {
                  Navigator.of(context).pop();
                  onOpenFullScreen();
                },
              ),
            ),
      child: LayoutBuilder(
        builder: (sheetCtx, constraints) {
          Widget buildScreen(BuildContext _) => CopilotScreen(
            repository: repository,
            initialPrompt: initialPrompt,
            autoSendInitialPrompt: autoSendInitialPrompt,
            contextCard: contextCard,
            onOpenRef: onOpenRef,
            embedInScaffold: false,
          );
          final Widget body = SupabaseConfig.isConfigured
              ? PrivateMessagingGate(
                  onExit: () => Navigator.of(sheetCtx).pop(),
                  onUnlocked: () {
                    if (!repository.connected) {
                      unawaited(repository.reload(quiet: false));
                    }
                  },
                  builder: buildScreen,
                )
              : buildScreen(sheetCtx);
          return MediaQuery(
            data: MediaQuery.of(
              sheetCtx,
            ).copyWith(size: constraints.biggest, viewInsets: EdgeInsets.zero),
            child: body,
          );
        },
      ),
    );
  }
}
