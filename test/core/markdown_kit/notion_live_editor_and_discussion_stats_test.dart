import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/markdown_kit/markdown_kit.dart';

void main() {
  group('NotionLiveEditor owner/author policy & live blocks', () {
    testWidgets(
      'locks non-owners out of editing and shows ownership notice when canEdit is false',
      (tester) async {
        tester.view.physicalSize = const Size(1100, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = TextEditingController(
          text: '# Breakout Plan\n\n- Entry above VWAP\n- Hard stop below LOD',
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 600,
                child: NotionLiveEditor(
                  controller: controller,
                  canEdit: false,
                  readOnlyNotice:
                      'Read-only: Only the note owner can edit this document.',
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        expect(
          find.text('Read-only: Only the note owner can edit this document.'),
          findsOneWidget,
        );
        expect(find.byType(UiEditorToolbar), findsNothing);
        expect(find.text('H1'), findsNothing);
      },
    );

    testWidgets(
      'mounts unified single-line toolbar with H1-H3 and themed dark-mode text styles',
      (tester) async {
        tester.view.physicalSize = const Size(1100, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = TextEditingController(
          text: '### **HI**\n\n- [ ] Check dark-mode contrast',
        );
        addTearDown(controller.dispose);

        final UiTheme darkTheme = UiTheme.dark();

        await tester.pumpWidget(
          MaterialApp(
            theme: darkTheme.toThemeData(),
            home: UiThemeScope(
              theme: darkTheme,
              child: Scaffold(
                body: SizedBox(
                  width: 900,
                  height: 600,
                  child: NotionLiveEditor(
                    controller: controller,
                    canEdit: true,
                    compact: true,
                    expands: false,
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        final Finder toolbarFinder = find.byType(UiEditorToolbar);
        expect(toolbarFinder, findsOneWidget);
        expect(
          find.descendant(of: toolbarFinder, matching: find.text('H1')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: toolbarFinder, matching: find.text('H2')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: toolbarFinder, matching: find.text('H3')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: toolbarFinder,
            matching: find.byTooltip('To-do checklist'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: toolbarFinder,
            matching: find.byTooltip('Inline code'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: toolbarFinder,
            matching: find.byTooltip('Insert divider'),
          ),
          findsOneWidget,
        );

        // Verify dark-mode text is never rendered as black.
        final DefaultTextStyle defaultTextStyle = tester.widget<DefaultTextStyle>(
          find
              .ancestor(
                of: find.byType(quill.QuillEditor).first,
                matching: find.byType(DefaultTextStyle),
              )
              .first,
        );
        expect(defaultTextStyle.style.color, isNot(Colors.black));
      },
    );
  });

  group('AppDiscussionStatsBar alignment and pluralization', () {
    testWidgets(
      'aligns stats flush to the right edge with no irregular trailing gap',
      (tester) async {
        tester.view.physicalSize = const Size(960, 400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const Key barKey = Key('discussion_stats_bar_container');

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  key: barKey,
                  width: 560,
                  child: const AppDiscussionStatsBar(
                    viewsCount: 1,
                    participantsCount: 1,
                    repliesCount: 2,
                    bookmarksCount: 0,
                    sharesCount: 1,
                    alignment: WrapAlignment.end,
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        final containerRect = tester.getRect(find.byKey(barKey));
        final shareTextRect = tester.getRect(find.text('share'));

        expect(find.text('view'), findsOneWidget);
        expect(find.text('participant'), findsOneWidget);
        expect(find.text('replies'), findsOneWidget);
        expect(find.text('saved'), findsOneWidget);
        expect(find.text('share'), findsOneWidget);

        // Rightmost metric sits flush against the container right edge.
        expect(
          (containerRect.right - shareTextRect.right).abs(),
          lessThanOrEqualTo(6.0),
        );
      },
    );
  });
}
