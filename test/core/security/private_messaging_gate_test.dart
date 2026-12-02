import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/security/private_messaging_gate.dart';
import 'package:alphajournal/features/auth/widgets/auth_carousel_panel.dart';

Widget _wrapGate(Widget child, {Size size = const Size(1280, 900)}) {
  return UiThemeScope(
    theme: UiTheme.dark(),
    child: MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: child,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PrivateMessagingGate', () {
    testWidgets(
      'shows loading state then first-time setup with desktop carousel and unlocks',
      (tester) async {
        final statusCompleter =
            Completer<({bool unlocked, bool hasIdentity})>();
        String? submittedPassphrase;

        await tester.pumpWidget(
          _wrapGate(
            PrivateMessagingGate(
              checkStatus: () => statusCompleter.future,
              unlockWithPassphrase: (passphrase) async {
                submittedPassphrase = passphrase;
              },
              onLogout: () {},
              builder: (_) => const Text('UNLOCKED_HOME'),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.text('Checking your encrypted messaging identity…'),
          findsOneWidget,
        );
        expect(find.byType(AuthCarouselPanel), findsOneWidget);
        expect(find.text('Create encrypted identity'), findsNothing);

        statusCompleter.complete((unlocked: false, hasIdentity: false));
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Secure private messaging'), findsOneWidget);
        expect(find.text('FIRST-TIME SETUP'), findsOneWidget);
        expect(
          find.textContaining('Recovery passphrase', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'Confirm recovery passphrase',
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(find.text('Create encrypted identity'), findsOneWidget);
        expect(find.text('Sign out'), findsOneWidget);

        final fields = find.byType(TextField);
        expect(fields, findsNWidgets(2));

        await tester.enterText(fields.at(0), 'correct horse battery staple');
        await tester.enterText(fields.at(1), 'different passphrase value');
        await tester.pump();

        expect(find.text('Passphrases do not match'), findsOneWidget);

        await tester.enterText(fields.at(1), 'correct horse battery staple');
        await tester.pump();

        await tester.ensureVisible(find.text('Create encrypted identity'));
        await tester.tap(find.text('Create encrypted identity'));
        await tester.pump(const Duration(milliseconds: 100));

        expect(submittedPassphrase, 'correct horse battery staple');
        expect(find.text('UNLOCKED_HOME'), findsOneWidget);
      },
    );

    testWidgets('shows returning-device unlock mode when identity exists', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapGate(
          PrivateMessagingGate(
            checkStatus: () async => (unlocked: false, hasIdentity: true),
            unlockWithPassphrase: (_) async {},
            builder: (_) => const Text('UNLOCKED_HOME'),
          ),
          size: const Size(430, 844),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(AuthCarouselPanel), findsNothing);
      expect(find.text('Unlock private messages'), findsOneWidget);
      expect(find.text('DEVICE UNLOCK'), findsOneWidget);
      expect(
        find.textContaining('Confirm recovery passphrase', findRichText: true),
        findsNothing,
      );
      expect(find.text('Unlock history'), findsOneWidget);
    });

    testWidgets(
      'hides creation form on connection failure and retries cleanly',
      (tester) async {
        int attempts = 0;

        await tester.pumpWidget(
          _wrapGate(
            PrivateMessagingGate(
              checkStatus: () async {
                attempts++;
                if (attempts == 1) {
                  throw StateError('Network unreachable');
                }
                return (unlocked: true, hasIdentity: true);
              },
              onLogout: () {},
              builder: (_) => const Text('UNLOCKED_HOME'),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Encrypted storage unavailable'), findsOneWidget);
        expect(find.text('Unable to continue'), findsOneWidget);
        expect(find.text('Network unreachable'), findsOneWidget);
        expect(find.text('Create encrypted identity'), findsNothing);
        expect(
          find.textContaining(
            'Confirm recovery passphrase',
            findRichText: true,
          ),
          findsNothing,
        );
        expect(find.text('Retry connection'), findsOneWidget);

        await tester.ensureVisible(find.text('Retry connection'));
        await tester.tap(find.text('Retry connection'));
        await tester.pump(const Duration(milliseconds: 100));

        expect(attempts, 2);
        expect(find.text('UNLOCKED_HOME'), findsOneWidget);
      },
    );

    testWidgets(
      'accepts shorter account login password when unlocking an existing identity',
      (tester) async {
        String? unlockedWith;
        await tester.pumpWidget(
          _wrapGate(
            PrivateMessagingGate(
              checkStatus: () async => (unlocked: false, hasIdentity: true),
              unlockWithPassphrase: (secret) async {
                unlockedWith = secret;
              },
              builder: (_) => const Text('UNLOCKED_HOME'),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        await tester.enterText(find.byType(TextField).first, 'pass1234');
        await tester.ensureVisible(find.text('Unlock history'));
        await tester.tap(find.text('Unlock history'));
        await tester.pump(const Duration(milliseconds: 100));

        expect(unlockedWith, 'pass1234');
        expect(find.text('UNLOCKED_HOME'), findsOneWidget);
      },
    );

    testWidgets('wrong passphrase never unlocks and displays error callout', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapGate(
          PrivateMessagingGate(
            checkStatus: () async => (unlocked: false, hasIdentity: true),
            unlockWithPassphrase: (_) async {
              throw StateError(
                'Incorrect password or recovery passphrase. Please check and try again.',
              );
            },
            builder: (_) => const Text('UNLOCKED_HOME'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.enterText(find.byType(TextField).first, 'wrong-secret-key');
      await tester.ensureVisible(find.text('Unlock history'));
      await tester.tap(find.text('Unlock history'));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('UNLOCKED_HOME'), findsNothing);
      expect(find.text('Unable to continue'), findsOneWidget);
      expect(
        find.text(
          'Incorrect password or recovery passphrase. Please check and try again.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('clicking Back (exit) invokes onExit and never unlocks', (
      tester,
    ) async {
      var exitCalls = 0;
      await tester.pumpWidget(
        _wrapGate(
          PrivateMessagingGate(
            checkStatus: () async => (unlocked: false, hasIdentity: true),
            unlockWithPassphrase: (_) async {},
            onExit: () => exitCalls++,
            onLogout: () {},
            builder: (_) => const Text('UNLOCKED_HOME'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.ensureVisible(find.text('Back'));
      await tester.tap(find.text('Back'));
      await tester.pump(const Duration(milliseconds: 100));

      expect(exitCalls, 1);
      expect(find.text('UNLOCKED_HOME'), findsNothing);
      expect(find.text('Unlock private messages'), findsOneWidget);
    });

    testWidgets(
      'supports forgot-passkey reset flow with validation, explicit confirmation, and unlock',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? resetPassphrase;
        await tester.pumpWidget(
          _wrapGate(
            PrivateMessagingGate(
              checkStatus: () async => (unlocked: false, hasIdentity: true),
              unlockWithPassphrase: (_) async {
                throw StateError('Wrong old passkey');
              },
              resetWithPassphrase: (secret) async {
                resetPassphrase = secret;
              },
              builder: (_) => const Text('UNLOCKED_HOME'),
            ),
            size: const Size(1280, 1200),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        // Open reset mode
        final openResetBtn = find.byKey(
          const ValueKey<String>('private-messaging-open-reset-button'),
        );
        expect(openResetBtn, findsOneWidget);
        await tester.ensureVisible(openResetBtn);
        await tester.pump();
        await tester.tap(openResetBtn);
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Reset encryption passkey'), findsOneWidget);
        expect(find.text('RESET PASSKEY'), findsOneWidget);

        final fields = find.byType(TextField);
        expect(fields, findsNWidgets(2));

        // Reject short passphrase
        await tester.enterText(fields.at(0), 'short');
        await tester.enterText(fields.at(1), 'short');
        await tester.pump(const Duration(milliseconds: 150));
        final submitBtn = find.byKey(
          const ValueKey<String>('private-messaging-reset-submit-button'),
        );
        await tester.ensureVisible(submitBtn);
        await tester.pump();
        await tester.tap(submitBtn);
        await tester.pump();
        expect(resetPassphrase, isNull);
        expect(find.textContaining('at least 16 characters'), findsOneWidget);

        // Reject without acknowledgment checkbox
        await tester.enterText(
          fields.at(0),
          'brand-new-recovery-passkey-2026',
        );
        await tester.enterText(
          fields.at(1),
          'brand-new-recovery-passkey-2026',
        );
        await tester.pump(const Duration(milliseconds: 150));
        await tester.ensureVisible(submitBtn);
        await tester.pump();
        await tester.tap(submitBtn);
        await tester.pump();
        expect(resetPassphrase, isNull);
        expect(
          find.text(
            'Please confirm that you understand earlier encrypted messages and AI history cannot be recovered.',
          ),
          findsOneWidget,
        );

        // Confirm acknowledgment and submit
        final ackBox = find.byKey(
          const ValueKey<String>('private-messaging-reset-ack-checkbox'),
        );
        await tester.ensureVisible(ackBox);
        await tester.pump();
        await tester.tap(
          find.descendant(of: ackBox, matching: find.byType(GestureDetector)),
        );
        await tester.pump();

        await tester.ensureVisible(submitBtn);
        await tester.pump();
        await tester.tap(submitBtn);
        await tester.pump(const Duration(milliseconds: 100));

        expect(resetPassphrase, 'brand-new-recovery-passkey-2026');
        expect(find.text('UNLOCKED_HOME'), findsOneWidget);
      },
    );
  });
}
