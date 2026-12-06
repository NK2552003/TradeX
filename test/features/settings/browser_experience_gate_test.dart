import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/privacy/consent_preferences.dart';
import 'package:alphajournal/features/settings/presentation/widgets/help/browser_experience_gate.dart';

class _MountCounterChild extends StatefulWidget {
  const _MountCounterChild({required this.onInit, required this.onDispose});

  final VoidCallback onInit;
  final VoidCallback onDispose;

  @override
  State<_MountCounterChild> createState() => _MountCounterChildState();
}

class _MountCounterChildState extends State<_MountCounterChild> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(child: Text('AUTH_SHELL_CHILD')),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'BrowserExperienceGate never unmounts child across cookie accept and install toast transitions',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ConsentController consent = ConsentController();
      int initCount = 0;
      int disposeCount = 0;

      await tester.pumpWidget(
        UiApp(
          theme: UiTheme.dark(),
          builder: (BuildContext context) => MaterialApp(
            theme: UiTheme.dark().toThemeData(),
            home: BrowserExperienceGate(
              consentController: consent,
              forceWebForTest: true,
              forceInstallAvailableForTest: true,
              initialPromptDelay: const Duration(milliseconds: 50),
              installAutoCollapseDuration: const Duration(milliseconds: 200),
              child: _MountCounterChild(
                onInit: () => initCount++,
                onDispose: () => disposeCount++,
              ),
            ),
          ),
        ),
      );

      expect(initCount, 1);
      expect(disposeCount, 0);

      // Hydrate consent -> cookie popover appears.
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(
        find.byKey(const ValueKey<String>('web-minimal-cookie-bar')),
        findsOneWidget,
      );
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Accept optional cookies -> cookie popover disappears, install toast appears.
      await consent.save(
        const ConsentPreferences(
          analytics: true,
          advertising: true,
          personalizedAds: true,
          affiliate: true,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(
        find.byKey(const ValueKey<String>('web-minimal-cookie-bar')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('web-install-toast')),
        findsOneWidget,
      );
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Let install toast auto-collapse -> both overlays hidden again.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('web-install-toast')),
        findsNothing,
      );
      expect(find.text('AUTH_SHELL_CHILD'), findsOneWidget);
      expect(initCount, 1);
      expect(disposeCount, 0);
    },
  );
}
