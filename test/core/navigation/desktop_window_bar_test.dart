import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel(
    AppDesktopWindowChrome.channelName,
  );

  group('AppDesktopWindowFrame custom macOS & Linux window chrome', () {
    late List<MethodCall> recordedCalls;

    setUp(() {
      recordedCalls = <MethodCall>[];
      AppDesktopWindowChrome.state.value = const AppDesktopWindowState();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            recordedCalls.add(call);
            if (call.method == 'getState') {
              return <String, Object>{
                'isMaximized': false,
                'isFullScreen': false,
                'isFocused': true,
              };
            }
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    testWidgets(
      'macOS renders theme-matched header bar with left 3-button controls and syncs dark/light theme',
      (WidgetTester tester) async {
        Future<void> pumpTheme(UiTheme theme) async {
          await tester.pumpWidget(
            UiApp(
              theme: theme,
              builder: (_) => const MaterialApp(
                home: AppDesktopWindowFrame(
                  platformOverride: TargetPlatform.macOS,
                  enabledOverride: true,
                  child: Scaffold(body: Center(child: Text('Body'))),
                ),
              ),
            ),
          );
          await tester.pump();
        }

        final UiTheme dark = UiTheme.dark();
        await pumpTheme(dark);

        final Container bar = tester.widget<Container>(
          find.byKey(const ValueKey<String>('desktop-window-bar')),
        );
        expect(
          (bar.decoration! as BoxDecoration).color,
          dark.colors.background,
        );
        expect(
          find.byKey(const ValueKey<String>('mac-window-controls')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('linux-window-controls')),
          findsNothing,
        );

        // macOS buttons sit on the left edge
        final double closeX = tester
            .getTopLeft(find.byKey(const ValueKey<String>('window-btn-close')))
            .dx;
        expect(closeX, lessThan(40));

        // Tap each custom control button -> invokes native channel methods
        await tester.tap(
          find.byKey(const ValueKey<String>('window-btn-minimize')),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('window-btn-maximize')),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('window-btn-close')),
        );
        await tester.pump();

        expect(
          recordedCalls.map((c) => c.method),
          containsAllInOrder(<String>[
            'syncTheme',
            'minimize',
            'toggleFullScreen',
            'close',
          ]),
        );

        // Theme switch pushes updated background ARGB to native NSWindow
        recordedCalls.clear();
        final UiTheme light = UiTheme.light();
        await pumpTheme(light);
        final MethodCall syncCall = recordedCalls.firstWhere(
          (c) => c.method == 'syncTheme',
        );
        final Map<Object?, Object?> args =
            syncCall.arguments as Map<Object?, Object?>;
        expect(args['isDark'], isFalse);
        expect(args['argb'], light.colors.background.toARGB32());
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Linux renders theme-matched header bar with right 3-button controls and live maximize/restore glyph',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          UiApp(
            theme: UiTheme.dark(),
            builder: (_) => const MaterialApp(
              home: AppDesktopWindowFrame(
                platformOverride: TargetPlatform.linux,
                enabledOverride: true,
                child: Scaffold(body: Center(child: Text('Body'))),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('linux-window-controls')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('mac-window-controls')),
          findsNothing,
        );

        // Linux controls sit on the right edge
        final double closeX = tester
            .getTopRight(find.byKey(const ValueKey<String>('window-btn-close')))
            .dx;
        expect(closeX, greaterThan(1240));
        expect(find.byIcon(Icons.crop_square_rounded), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('window-btn-maximize')),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('window-btn-minimize')),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('window-btn-close')),
        );
        await tester.pump();
        expect(
          recordedCalls.map((c) => c.method),
          containsAll(<String>['toggleMaximize', 'minimize', 'close']),
        );

        // Live state update flips maximize icon to restore icon
        AppDesktopWindowChrome.state.value = const AppDesktopWindowState(
          isMaximized: true,
          isFocused: true,
        );
        await tester.pump();
        expect(find.byIcon(Icons.filter_none_rounded), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Non-macOS/Linux platforms render child directly with no custom window bar',
      (WidgetTester tester) async {
        for (final TargetPlatform platform in const <TargetPlatform>[
          TargetPlatform.android,
          TargetPlatform.iOS,
          TargetPlatform.windows,
        ]) {
          await tester.pumpWidget(
            UiApp(
              theme: UiTheme.dark(),
              builder: (_) => MaterialApp(
                home: AppDesktopWindowFrame(
                  platformOverride: platform,
                  child: const Text('Plain Body'),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(
            find.byKey(const ValueKey<String>('desktop-window-bar')),
            findsNothing,
          );
          expect(find.text('Plain Body'), findsOneWidget);
        }
      },
    );
  });
}
