import 'package:flutter_test/flutter_test.dart';

import 'package:alphajournal/core/update/app_update.dart';

void main() {
  group('AppSemanticVersion', () {
    test('orders stable, prerelease, and numeric identifiers correctly', () {
      expect(
        AppSemanticVersion.parse(
          '1.0.0',
        ).compareTo(AppSemanticVersion.parse('1.0.0-rc.1')),
        greaterThan(0),
      );
      expect(
        AppSemanticVersion.parse(
          '1.0.0-rc.10',
        ).compareTo(AppSemanticVersion.parse('1.0.0-rc.2')),
        greaterThan(0),
      );
      expect(AppSemanticVersion.parse('v2.3.4+91').toString(), '2.3.4');
      expect(
        AppSemanticVersion.parse(
          '1.0.0-beta.1',
        ).compareTo(AppSemanticVersion.parse('1.0.0-beta')),
        greaterThan(0),
      );
      expect(
        AppSemanticVersion.parse(
          '1.0.0',
        ).compareTo(AppSemanticVersion.parse('1.0.0-beta')),
        greaterThan(0),
      );
      expect(AppSemanticVersion.parse('1.0.0-beta').channel, 'beta');
      expect(AppSemanticVersion.parse('1.0.0-beta').isPrerelease, isTrue);
      expect(AppSemanticVersion.parse('1.0.0').channel, 'stable');
      expect(AppSemanticVersion.parse('1.0.0').isPrerelease, isFalse);
    });

    test('rejects malformed versions', () {
      expect(() => AppSemanticVersion.parse('1.2'), throwsFormatException);
      expect(() => AppSemanticVersion.parse('release'), throwsFormatException);
      expect(() => AppSemanticVersion.parse('1.02.3'), throwsFormatException);
      expect(
        () => AppSemanticVersion.parse('1.2.3-rc.01'),
        throwsFormatException,
      );
    });
  });

  group('AppPlatformRelease', () {
    final current = AppBuildIdentity(
      appName: 'AlphaJournal',
      packageName: 'com.nk2552003.alphajournal',
      platform: 'android',
      version: AppSemanticVersion.parse('1.0.0'),
      buildNumber: 5,
    );

    AppPlatformRelease release({
      String latest = '1.0.0',
      int latestBuild = 5,
      String minimum = '1.0.0',
      int minimumBuild = 1,
    }) => AppPlatformRelease(
      enabled: true,
      latestVersion: AppSemanticVersion.parse(latest),
      latestBuildNumber: latestBuild,
      minimumVersion: AppSemanticVersion.parse(minimum),
      minimumBuildNumber: minimumBuild,
      updateUri: Uri.parse('https://alphajournal.in/download'),
      summary: 'Update available.',
    );

    test('uses build numbers when semantic versions match', () {
      expect(
        release(latestBuild: 6).urgencyFor(current),
        AppUpdateUrgency.recommended,
      );
      expect(
        release(minimumBuild: 6).urgencyFor(current),
        AppUpdateUrgency.required,
      );
      expect(release().urgencyFor(current), AppUpdateUrgency.none);
    });

    test('requires versions below the minimum supported release', () {
      expect(
        release(latest: '2.0.0', minimum: '1.1.0').urgencyFor(current),
        AppUpdateUrgency.required,
      );
    });
  });

  test('manifest rejects unsupported schemas and insecure update URLs', () {
    expect(
      () => AppUpdateManifest.fromJson(<String, dynamic>{
        'schema_version': 2,
        'platforms': <String, dynamic>{},
      }),
      throwsFormatException,
    );
    final manifest = AppUpdateManifest.fromJson(<String, dynamic>{
      'schema_version': 1,
      'platforms': <String, dynamic>{
        'web': <String, dynamic>{
          'enabled': true,
          'latest_version': '1.0.1',
          'latest_build_number': 2,
          'minimum_supported_version': '1.0.0',
          'minimum_build_number': 1,
          'update_url': 'http://example.test/update',
          'summary': 'A safe summary.',
        },
      },
    });
    expect(manifest.platforms['web']?.updateUri, isNull);
  });

  test('manifest rejects a minimum release newer than the latest release', () {
    expect(
      () => AppUpdateManifest.fromJson(<String, dynamic>{
        'schema_version': 1,
        'platforms': <String, dynamic>{
          'web': <String, dynamic>{
            'enabled': true,
            'latest_version': '1.0.0',
            'latest_build_number': 1,
            'minimum_supported_version': '1.0.1',
            'minimum_build_number': 1,
            'update_url': 'https://app.alphajournal.in',
            'summary': 'Invalid release order.',
          },
        },
      }),
      throwsFormatException,
    );
  });

  test('manifest parses downloads, channels, changes, and rejects insecure download URLs', () {
    const validSha =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    final manifest = AppUpdateManifest.fromJson(<String, dynamic>{
      'schema_version': 1,
      'release_tag': 'v1.0.0-beta',
      'channel': 'beta',
      'prerelease': true,
      'release_notes_url': 'https://github.com/NK2552003/TradeX/releases/tag/v1.0.0-beta',
      'checksums_url':
          'https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta/SHA256SUMS.txt',
      'changes': <String>['Multi-platform beta installers', 'Check for updates upgrade'],
      'platforms': <String, dynamic>{
        'macos': <String, dynamic>{
          'enabled': true,
          'latest_version': '1.0.0-beta',
          'latest_build_number': 1,
          'minimum_supported_version': '1.0.0-beta',
          'minimum_build_number': 1,
          'update_url':
              'https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta/AlphaJournal-1.0.0-beta-macos-arm64.dmg',
          'summary': 'Download the latest macOS beta DMG.',
          'downloads': <Map<String, dynamic>>[
            <String, dynamic>{
              'filename': 'AlphaJournal-1.0.0-beta-macos-arm64.dmg',
              'label': 'macOS Disk Image (arm64, .dmg)',
              'format': 'dmg',
              'arch': 'arm64',
              'url':
                  'https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta/AlphaJournal-1.0.0-beta-macos-arm64.dmg',
              'size_bytes': 45 * 1024 * 1024,
              'sha256': validSha,
              'primary': true,
              'signed': false,
            },
            <String, dynamic>{
              'filename': 'insecure.dmg',
              'label': 'Insecure',
              'format': 'dmg',
              'arch': 'arm64',
              'url': 'http://insecure.example/AlphaJournal.dmg',
              'size_bytes': 1024,
              'sha256': 'not-a-valid-sha',
            },
          ],
        },
      },
    });

    final macos = manifest.platforms['macos']!;
    expect(manifest.isPrerelease, isTrue);
    expect(manifest.checksumsUri?.path, endsWith('/SHA256SUMS.txt'));
    expect(macos.effectiveTag, 'v1.0.0-beta');
    expect(macos.effectiveChannel, 'beta');
    expect(macos.changes, hasLength(2));
    expect(macos.downloads, hasLength(1));
    expect(macos.primaryDownload?.filename, 'AlphaJournal-1.0.0-beta-macos-arm64.dmg');
    expect(macos.primaryDownload?.formattedSize, '45.0 MB');
    expect(macos.primaryDownload?.sha256, validSha);
    expect(macos.hasUnsignedDownloads, isTrue);
  });
}
