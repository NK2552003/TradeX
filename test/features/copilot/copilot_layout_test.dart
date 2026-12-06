import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/widgets/app_scaffold.dart';
import 'package:alphajournal/features/copilot/copilot.dart';
import 'package:alphajournal/features/copilot/data/copilot_api.dart';
import 'package:alphajournal/features/copilot/models/workspace_mutations.dart';
import 'package:alphajournal/features/copilot/presentation/chat_pane.dart';
import 'package:alphajournal/features/copilot/presentation/page_editor.dart';
import 'package:alphajournal/core/markdown_kit/markdown_editor_field.dart';

class MemoryCopilotApi extends CopilotApi {
  MemoryCopilotApi(this.state);
  Json state;
  bool failSave = false;
  @override
  Future<Json> getWorkspace() async => jsonDecode(jsonEncode(state)) as Json;
  @override
  Future<Json> action(Json body) async {
    if (failSave) {
      throw const CopilotApiException('This page changed elsewhere.', 409);
    }
    final page = records(
      state['pages'],
    ).firstWhere((p) => p['id'] == body['id']);
    page.addAll({...body, 'revision': (page['revision'] as int) + 1});
    state['pages'] = [page];
    return page;
  }
}

class _AutoSpeakApi extends CopilotApi {
  _AutoSpeakApi() : state = initialWorkspace();
  final Json state;

  @override
  Future<Json> getWorkspace() async => jsonDecode(jsonEncode(state)) as Json;

  @override
  Future<Json> action(Json body) async => WorkspaceMutations.apply(state, body);

  @override
  Stream<Json> run(String threadId, Json body, {bool approval = false}) async* {
    final thread = records(
      state['threads'],
    ).firstWhere((t) => t['id'] == threadId);
    final stamp = DateTime.now().toUtc().toIso8601String();
    (thread['messages'] as List).addAll(<Json>[
      {
        'id': 'u-1',
        'role': 'user',
        'body': body['prompt'],
        'status': 'complete',
        'createdAt': stamp,
      },
      {
        'id': 'a-1',
        'role': 'assistant',
        'body': 'NVDA support is near 132 with bullish breadth.',
        'status': 'complete',
        'createdAt': stamp,
      },
    ]);
    yield {'type': 'started', 'messageId': 'a-1'};
    yield {
      'type': 'delta',
      'text': 'NVDA support is near 132 with bullish breadth.',
    };
    yield {'type': 'done'};
  }
}

void main() {
  setUpAll(() async {
    final regular = FontLoader('NotoSans')
      ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'));
    final mono = FontLoader('NotoSansMono')
      ..addFont(rootBundle.load('assets/fonts/NotoSansMono-Regular.ttf'));
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait([regular.load(), mono.load(), icons.load()]);
  });
  for (final width in [390.0, 768.0, 1440.0]) {
    testWidgets(
      'Copilot adapts at $width without extra desktop panes or overflow',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = CopilotController(autoLoad: false)..connected = true;
        final captureKey = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: UiTheme.dark().toThemeData(),
            home: Scaffold(
              body: RepaintBoundary(
                key: captureKey,
                child: CopilotScreen(repository: controller),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('A sharper question.\nA clearer edge.'),
          findsOneWidget,
        );
        expect(find.byType(UiThreePane), findsNothing);
        expect(
          find.byType(UiSplitPane),
          width >= 905 ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
        if (const bool.fromEnvironment('COPILOT_CAPTURE')) {
          await tester.runAsync(() async {
            final boundary =
                captureKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(
              '/tmp/alphajournal-copilot-${width.toInt()}.png',
            ).writeAsBytes(png!.buffer.asUint8List());
            image.dispose();
          });
        }
        await tester.tap(
          find
              .byWidgetPredicate(
                (w) =>
                    (w is Tooltip &&
                        (w.message == 'Library' || w.message == 'Workspace')) ||
                    (w is Text &&
                        (w.data == 'Library' || w.data == 'Workspace')),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.text('New conversation'), findsWidgets);
        if (const bool.fromEnvironment('COPILOT_CAPTURE')) {
          await capture(tester, captureKey, 'workspace-${width.toInt()}');
        }
        expect(tester.takeException(), isNull);
        if (width >= 905) {
          expect(
            tester.widget<UiSplitPane>(find.byType(UiSplitPane)).showDetail,
            isTrue,
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      },
    );
  }

  testWidgets(
    'Page editor autosaves changes and retains a conflicting local draft',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(768, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = initialWorkspace();
      final page = {
        'id': 'page-1',
        'title': 'Trade plan',
        'body': 'First draft',
        'spaceId': 'research',
        'revision': 1,
      };
      state['pages'] = [page];
      final api = MemoryCopilotApi(state);
      final controller = CopilotController(
        api: api,
        initialState: CopilotWorkspace.fromJson(state),
        autoLoad: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: UiTheme.dark().toThemeData(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: CopilotPageEditor(
                controller: controller,
                page: WorkspacePage.fromJson(page),
                onClose: () {},
                onDiscuss: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final visual = tester.widget<quill.QuillEditor>(
        find.byType(quill.QuillEditor),
      );
      visual.controller.updateSelection(
        const TextSelection(baseOffset: 0, extentOffset: 5),
        quill.ChangeSource.local,
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Bold'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(controller.workspace.pages.single.body, contains('**First**'));
      await tester.tap(find.text('Markdown'));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(RichMarkdownEditorField),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'Updated plan');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(records(api.state['pages']).single['body'], 'Updated plan');
      api.failSave = true;
      await tester.enterText(field, 'Keep this local draft');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('This page changed elsewhere.'),
        findsOneWidget,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('copilot.draft.local-owner.page-1'),
        contains('Keep this local draft'),
      );
      expect(records(api.state['pages']).single['body'], 'Updated plan');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      controller.dispose();
    },
  );

  testWidgets(
    'CopilotChatPane triggers onSpeakMessage when voiceAutoSpeak is enabled',
    (tester) async {
      tester.view.physicalSize = const Size(960, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _AutoSpeakApi();
      api.state['settings']['voiceAutoSpeak'] = true;
      final controller = CopilotController(api: api, autoLoad: false)
        ..connected = true;
      await controller.reload();

      String? spokenText;
      await tester.pumpWidget(
        MaterialApp(
          theme: UiTheme.dark().toThemeData(),
          home: Scaffold(
            body: CopilotChatPane(
              controller: controller,
              onSpeakMessage: (text) => spokenText = text,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).last, 'Check NVDA');
      await tester.pumpAndSettle();
      final sendBtn = find.byWidgetPredicate(
        (w) => w is UiButton && w.label == 'Send message',
      );
      await tester.tap(sendBtn);
      await tester.pumpAndSettle();

      expect(controller.error, isNull);
      expect(controller.activeThread?.messages, isNotEmpty);
      expect(spokenText, 'NVDA support is near 132 with bullish breadth.');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      controller.dispose();
    },
  );

  testWidgets(
    'CopilotScreen scrollable chat starts from top under transparent header overlay',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _AutoSpeakApi();
      final controller = CopilotController(
        api: api,
        initialState: CopilotWorkspace.fromJson(api.state),
        autoLoad: false,
      )..connected = true;
      await controller.sendPrompt('Summarize INTC');
      await tester.pumpWidget(
        MaterialApp(
          theme: UiTheme.dark().toThemeData(),
          home: Scaffold(body: CopilotScreen(repository: controller)),
        ),
      );
      await tester.pumpAndSettle();

      final Rect screenRect = tester.getRect(find.byType(CopilotScreen));
      final Rect chatRect = tester.getRect(find.byType(CopilotChatPane));
      final Rect listRect = tester.getRect(find.byType(ListView));
      final Rect headerRect = tester.getRect(find.text('Copilot').last);

      // Scrollable container extends full-height to the top behind the header.
      expect(chatRect.top, lessThan(headerRect.top));
      expect((listRect.top - screenRect.top).abs(), lessThanOrEqualTo(2));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      controller.dispose();
    },
  );

  testWidgets(
    'Mobile AppScaffold omits duplicate Copilot heading and hosts icons in AppTopBar',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        UiApp(
          theme: UiTheme.dark(),
          builder: (_) => const MaterialApp(
            home: AppScaffold(initialDestination: 'ai_copilot'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final topBar = find.byType(AppTopBar);
      final copilotBody = find.byType(CopilotScreen);
      expect(topBar, findsOneWidget);
      expect(copilotBody, findsOneWidget);

      // Duplicate in-body Copilot header icons & title are moved into AppTopBar.
      expect(
        find.descendant(
          of: topBar,
          matching: find.byKey(const ValueKey<String>('ai-global-header-settings')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: topBar,
          matching: find.byKey(const ValueKey<String>('ai-global-header-library')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: copilotBody,
          matching: find.byIcon(Icons.tune_rounded),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: copilotBody,
          matching: find.byIcon(Icons.space_dashboard_outlined),
        ),
        findsNothing,
      );

      // Tapping Library inside the global header switches to workspace with Back.
      await tester.tap(
        find.byKey(const ValueKey<String>('ai-global-header-library')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: topBar,
          matching: find.byIcon(Icons.arrow_back_rounded),
        ),
        findsOneWidget,
      );

      // Tapping Back returns to conversation cleanly.
      await tester.tap(
        find.descendant(
          of: topBar,
          matching: find.byIcon(Icons.arrow_back_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      '/tmp/alphajournal-copilot-$name.png',
    ).writeAsBytes(png!.buffer.asUint8List());
    image.dispose();
  });
}
