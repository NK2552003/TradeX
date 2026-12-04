import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/update/app_update.dart';

void main() {
  Widget wrap(Widget child, {bool dark = false}) {
    return MaterialApp(
      theme: (dark ? UiTheme.dark() : UiTheme.light()).toThemeData(),
      builder: (context, inner) => UiToastScope(child: inner ?? const SizedBox()),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );
  }

  test('checked-in web/app-update.json parses cleanly for all 6 platforms', () {
    final raw = File('web/app-update.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final manifest = AppUpdateManifest.fromJson(decoded);
    expect(manifest.releaseTag, isNotEmpty);
    for (final platform in const <String>[
      'web',
      'android',
      'ios',
      'macos',
      'windows',
      'linux',
    ]) {
      final release = manifest.platforms[platform];
      expect(release, isNotNull, reason: 'Missing platform $platform');
      expect(release!.latestVersion.toString(), isNotEmpty);
    }
  });

  testWidgets('AppReleaseVersionCard displays beta channel and opens update dialog', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(480, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var requestCount = 0;
    final service = AppUpdateService(
      client: MockClient((_) async {
        requestCount++;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'schema_version': 1,
            'release_tag': 'v1.0.0-beta.2',
            'channel': 'beta',
            'prerelease': true,
            'release_notes_url':
                'https://github.com/NK2552003/TradeX/releases/tag/v1.0.0-beta.2',
            'checksums_url':
                'https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta.2/SHA256SUMS.txt',
            'changes': <String>[
              'Automated multi-platform installers for macOS, Windows, Linux, and Android.',
            ],
            'platforms': <String, dynamic>{
              'macos': <String, dynamic>{
                'enabled': true,
                'latest_version': '1.0.0-beta.2',
                'latest_build_number': 2,
                'minimum_supported_version': '1.0.0-beta',
                'minimum_build_number': 1,
                'update_url':
                    'https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta.2/AlphaJournal-1.0.0-beta.2-macos-universal.dmg',
                'summary': 'Download the latest macOS beta disk image (.dmg).',
                'downloads': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'filename': 'AlphaJournal-1.0.0-beta.2-macos-universal.dmg',
                    'label': 'macOS Disk Image (universal, .dmg)',
                    'format': 'dmg',
                    'arch': 'universal',
                    'url':
                        'https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta.2/AlphaJournal-1.0.0-beta.2-macos-universal.dmg',
                    'size_bytes': 52 * 1024 * 1024,
                    'primary': true,
                    'signed': false,
                  },
                  <String, dynamic>{
                    'filename': 'AlphaJournal-1.0.0-beta.2-macos-universal.zip',
                    'label': 'macOS Portable App (universal, .zip)',
                    'format': 'zip',
                    'arch': 'universal',
                    'url':
                        'https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta.2/AlphaJournal-1.0.0-beta.2-macos-universal.zip',
                    'size_bytes': 50 * 1024 * 1024,
                    'primary': false,
                    'signed': false,
                  },
                ],
              },
            },
          }),
          200,
        );
      }),
      manifestUri: Uri.parse('https://alphajournal.in/app-update.json'),
      identityLoader: () async => AppBuildIdentity(
        appName: 'AlphaJournal',
        packageName: 'com.nk2552003.alphajournal',
        platform: 'macos',
        version: AppSemanticVersion.parse('1.0.0-beta'),
        buildNumber: 1,
      ),
    );

    await tester.pumpWidget(wrap(AppReleaseVersionCard(service: service)));
    await tester.pumpAndSettle();

    expect(find.text('1.0.0-beta'), findsOneWidget);
    expect(find.text('Beta'), findsAtLeastNWidgets(1));

    final checkButton = find.text('Check for updates');
    await tester.ensureVisible(checkButton);
    await tester.tap(checkButton);
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(requestCount, 1);
    expect(find.text('Update available'), findsOneWidget);
    expect(find.text('v1.0.0-beta.2'), findsOneWidget);
    expect(find.text('Download DMG'), findsOneWidget);
    expect(find.textContaining('ZIP'), findsOneWidget);
    expect(find.text('SHA-256 checksums'), findsOneWidget);
    expect(find.text("What's new"), findsOneWidget);
    expect(tester.takeException(), isNull);

    final laterButton = find.text('Later');
    await tester.ensureVisible(laterButton);
    await tester.tap(laterButton);
    await tester.pumpAndSettle();
    expect(find.text('Update available'), findsNothing);
  });

  testWidgets(
    'AppReleaseVersionCard and update prompt direct Android mobile devices to Google Play',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tester.view.physicalSize = const Size(420, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = AppUpdateService(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode(<String, dynamic>{
              'schema_version': 1,
              'release_tag': 'v1.0.0-beta.2',
              'channel': 'beta',
              'prerelease': true,
              'release_notes_url':
                  'https://github.com/NK2552003/TradeX/releases/tag/v1.0.0-beta.2',
              'checksums_url':
                  'https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta.2/SHA256SUMS.txt',
              'platforms': <String, dynamic>{
                'android': <String, dynamic>{
                  'enabled': true,
                  'latest_version': '1.0.0-beta.2',
                  'latest_build_number': 3,
                  'minimum_supported_version': '1.0.0-beta',
                  'minimum_build_number': 1,
                  'update_url':
                      'https://play.google.com/store/apps/details?id=com.nk2552003.alphajournal',
                  'summary':
                      'Update AlphaJournal through Google Play for the latest features and fixes.',
                  'downloads': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'filename':
                          'AlphaJournal-1.0.0-beta.2-android-universal.apk',
                      'label': 'Android Universal APK',
                      'format': 'apk',
                      'arch': 'universal',
                      'url':
                          'https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta.2/AlphaJournal-1.0.0-beta.2-android-universal.apk',
                      'size_bytes': 40 * 1024 * 1024,
                      'primary': true,
                      'signed': false,
                    },
                  ],
                },
              },
            }),
            200,
          ),
        ),
        manifestUri: Uri.parse('https://alphajournal.in/app-update.json'),
        identityLoader: () async => AppBuildIdentity(
          appName: 'AlphaJournal',
          packageName: 'com.nk2552003.alphajournal',
          platform: 'android',
          version: AppSemanticVersion.parse('1.0.0-beta.1'),
          buildNumber: 2,
        ),
      );

      await tester.pumpWidget(wrap(AppReleaseVersionCard(service: service)));
      await tester.pumpAndSettle();

      expect(find.text('Google Play'), findsOneWidget);
      expect(find.text('All releases'), findsNothing);

      final checkButton = find.text('Check for updates');
      await tester.ensureVisible(checkButton);
      await tester.tap(checkButton);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Update on Google Play'), findsOneWidget);
      expect(find.text('Download APK'), findsNothing);
      expect(find.text('Beta / unsigned installer note'), findsNothing);
      expect(find.text('SHA-256 checksums'), findsNothing);
      expect(tester.takeException(), isNull);

      final laterButton = find.text('Later');
      await tester.ensureVisible(laterButton);
      await tester.tap(laterButton);
      await tester.pumpAndSettle();
    },
  );
}
