import 'package:flutter/foundation.dart';

enum AppUpdateUrgency { none, recommended, required }

@immutable
class AppSemanticVersion implements Comparable<AppSemanticVersion> {
  const AppSemanticVersion._({
    required this.major,
    required this.minor,
    required this.patch,
    required this.prerelease,
  });

  factory AppSemanticVersion.parse(String raw) {
    final normalized = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final withoutBuild = normalized.split('+').first;
    final versionParts = withoutBuild.split('-');
    final core = versionParts.first.split('.');
    if (core.length != 3 ||
        core.any(
          (part) =>
              int.tryParse(part) == null ||
              (part.length > 1 && part.startsWith('0')),
        )) {
      throw FormatException('Invalid semantic version', raw);
    }
    final prerelease = versionParts.length <= 1
        ? const <String>[]
        : versionParts.sublist(1).join('-').split('.');
    if (prerelease.any(
      (part) =>
          part.isEmpty ||
          !RegExp(r'^[0-9A-Za-z-]+$').hasMatch(part) ||
          (int.tryParse(part) != null &&
              part.length > 1 &&
              part.startsWith('0')),
    )) {
      throw FormatException('Invalid semantic prerelease', raw);
    }
    return AppSemanticVersion._(
      major: int.parse(core[0]),
      minor: int.parse(core[1]),
      patch: int.parse(core[2]),
      prerelease: List<String>.unmodifiable(prerelease),
    );
  }

  static AppSemanticVersion? tryParse(String raw) {
    try {
      return AppSemanticVersion.parse(raw);
    } on FormatException {
      return null;
    }
  }

  final int major;
  final int minor;
  final int patch;
  final List<String> prerelease;

  bool get isPrerelease => prerelease.isNotEmpty;

  String get channel {
    if (prerelease.isEmpty) return 'stable';
    final first = prerelease.first.toLowerCase();
    if (first.startsWith('alpha')) return 'alpha';
    if (first.startsWith('beta')) return 'beta';
    if (first.startsWith('rc')) return 'rc';
    return 'preview';
  }

  String get channelDisplay => switch (channel) {
    'alpha' => 'Alpha',
    'beta' => 'Beta',
    'rc' => 'Release Candidate',
    'preview' => 'Preview',
    _ => 'Stable',
  };

  @override
  int compareTo(AppSemanticVersion other) {
    for (final comparison in <int>[
      major.compareTo(other.major),
      minor.compareTo(other.minor),
      patch.compareTo(other.patch),
    ]) {
      if (comparison != 0) return comparison;
    }
    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    if (prerelease.isEmpty) return 1;
    if (other.prerelease.isEmpty) return -1;
    final length = prerelease.length > other.prerelease.length
        ? prerelease.length
        : other.prerelease.length;
    for (var index = 0; index < length; index++) {
      if (index >= prerelease.length) return -1;
      if (index >= other.prerelease.length) return 1;
      final left = prerelease[index];
      final right = other.prerelease[index];
      final leftNumber = int.tryParse(left);
      final rightNumber = int.tryParse(right);
      final int comparison;
      if (leftNumber != null && rightNumber != null) {
        comparison = leftNumber.compareTo(rightNumber);
      } else if (leftNumber != null) {
        comparison = -1;
      } else if (rightNumber != null) {
        comparison = 1;
      } else {
        comparison = left.compareTo(right);
      }
      if (comparison != 0) return comparison;
    }
    return 0;
  }

  @override
  String toString() {
    final core = '$major.$minor.$patch';
    return prerelease.isEmpty ? core : '$core-${prerelease.join('.')}';
  }
}

@immutable
class AppBuildIdentity {
  const AppBuildIdentity({
    required this.appName,
    required this.packageName,
    required this.platform,
    required this.version,
    required this.buildNumber,
  });

  static const String defaultAndroidPackageName = 'com.nk2552003.alphajournal';

  static Uri playStoreUriForPackage(String packageName) {
    final id = packageName.trim().isEmpty
        ? defaultAndroidPackageName
        : packageName.trim();
    return Uri.https('play.google.com', '/store/apps/details', <String, String>{
      'id': id,
    });
  }

  final String appName;
  final String packageName;
  final String platform;
  final AppSemanticVersion version;
  final int buildNumber;

  String get displayVersion => '${version.toString()}+$buildNumber';
  String get channel => version.channel;
  String get channelDisplay => version.channelDisplay;
  bool get isPrerelease => version.isPrerelease;
  bool get isAndroid => platform == 'android';
  bool get isIos => platform == 'ios';
  bool get usesPlayStore => isAndroid;
  bool get usesAppStore => isIos;
  Uri get playStoreUri => playStoreUriForPackage(packageName);
  Uri get appStoreUri => Uri.https('apps.apple.com', '/app/alphajournal');
}

@immutable
class AppReleaseDownload {
  const AppReleaseDownload({
    required this.filename,
    required this.label,
    required this.format,
    required this.arch,
    required this.downloadUri,
    required this.sizeBytes,
    required this.sha256,
    required this.isPrimary,
    required this.isSigned,
  });

  static AppReleaseDownload? tryFromJson(Map<String, dynamic> json) {
    final uri = _secureUri(json['url']);
    final filename = (json['filename'] as String? ?? '').trim();
    if (uri == null || filename.isEmpty || filename.length > 180) return null;
    final labelRaw = (json['label'] as String? ?? filename).trim();
    final label = labelRaw.isEmpty
        ? filename
        : (labelRaw.length > 120 ? labelRaw.substring(0, 120) : labelRaw);
    final format = (json['format'] as String? ?? '').trim().toLowerCase();
    final arch = (json['arch'] as String? ?? 'universal').trim();
    final rawSize = json['size_bytes'];
    final sizeBytes = switch (rawSize) {
      final int value when value >= 0 => value,
      final String text => int.tryParse(text) ?? 0,
      _ => 0,
    };
    final rawSha = (json['sha256'] as String? ?? '').trim().toLowerCase();
    final sha256 = RegExp(r'^[a-f0-9]{64}$').hasMatch(rawSha) ? rawSha : null;
    return AppReleaseDownload(
      filename: filename,
      label: label,
      format: format,
      arch: arch.isEmpty ? 'universal' : arch,
      downloadUri: uri,
      sizeBytes: sizeBytes < 0 ? 0 : sizeBytes,
      sha256: sha256,
      isPrimary: json['primary'] == true,
      isSigned: json['signed'] != false,
    );
  }

  final String filename;
  final String label;
  final String format;
  final String arch;
  final Uri downloadUri;
  final int sizeBytes;
  final String? sha256;
  final bool isPrimary;
  final bool isSigned;

  String get formattedSize {
    if (sizeBytes <= 0) return '';
    if (sizeBytes < 1024) return '$sizeBytes B';
    final kb = sizeBytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
    final gb = mb / 1024;
    return '${gb.toStringAsFixed(2)} GB';
  }

  String get shortLabel {
    final ext = format.isNotEmpty ? format.toUpperCase() : filename;
    final archText = arch.isNotEmpty && arch != 'universal' ? ' ($arch)' : '';
    final sizeText = formattedSize.isNotEmpty ? ' · $formattedSize' : '';
    return '$ext$archText$sizeText';
  }
}

@immutable
class AppPlatformRelease {
  const AppPlatformRelease({
    required this.enabled,
    required this.latestVersion,
    required this.latestBuildNumber,
    required this.minimumVersion,
    required this.minimumBuildNumber,
    required this.updateUri,
    required this.summary,
    this.releaseTag,
    this.channel,
    this.isPrerelease,
    this.releaseUri,
    this.changes = const <String>[],
    this.downloads = const <AppReleaseDownload>[],
  });

  factory AppPlatformRelease.fromJson(
    Map<String, dynamic> json, {
    String? fallbackReleaseTag,
    List<String> fallbackChanges = const <String>[],
  }) {
    final latestVersion = AppSemanticVersion.parse(
      json['latest_version'] as String,
    );
    final minimumVersion = AppSemanticVersion.parse(
      json['minimum_supported_version'] as String,
    );
    final latestBuildNumber = _nonNegativeInt(json['latest_build_number']);
    final minimumBuildNumber = _nonNegativeInt(json['minimum_build_number']);
    if (_compareVersionAndBuild(
          minimumVersion,
          minimumBuildNumber,
          latestVersion,
          latestBuildNumber,
        ) >
        0) {
      throw const FormatException(
        'Minimum supported release cannot exceed latest release',
      );
    }
    final updateUri = _secureUri(json['update_url']);
    final releaseUri = _secureUri(json['release_url']);
    final summary = (json['summary'] as String? ?? '').trim();
    if (summary.length > 500) {
      throw const FormatException('Update summary is too long');
    }
    final releaseTagRaw = (json['release_tag'] as String? ?? '').trim();
    final releaseTag = releaseTagRaw.isNotEmpty
        ? releaseTagRaw
        : fallbackReleaseTag;
    final channelRaw = (json['channel'] as String? ?? '').trim().toLowerCase();
    final parsedChanges = _parseStringList(json['changes'], maxItems: 12);
    final downloads = _parseDownloads(json['downloads']);
    return AppPlatformRelease(
      enabled: json['enabled'] != false,
      latestVersion: latestVersion,
      latestBuildNumber: latestBuildNumber,
      minimumVersion: minimumVersion,
      minimumBuildNumber: minimumBuildNumber,
      updateUri: updateUri,
      summary: summary,
      releaseTag: releaseTag,
      channel: channelRaw.isEmpty ? latestVersion.channel : channelRaw,
      isPrerelease: json['prerelease'] is bool
          ? json['prerelease'] as bool
          : latestVersion.isPrerelease,
      releaseUri: releaseUri,
      changes: parsedChanges.isNotEmpty ? parsedChanges : fallbackChanges,
      downloads: downloads,
    );
  }

  final bool enabled;
  final AppSemanticVersion latestVersion;
  final int latestBuildNumber;
  final AppSemanticVersion minimumVersion;
  final int minimumBuildNumber;
  final Uri? updateUri;
  final String summary;
  final String? releaseTag;
  final String? channel;
  final bool? isPrerelease;
  final Uri? releaseUri;
  final List<String> changes;
  final List<AppReleaseDownload> downloads;

  String get latestDisplay => '$latestVersion+$latestBuildNumber';
  String get effectiveChannel => channel ?? latestVersion.channel;
  bool get effectiveIsPrerelease => isPrerelease ?? latestVersion.isPrerelease;
  String get effectiveTag => releaseTag ?? 'v$latestVersion';

  AppReleaseDownload? get primaryDownload {
    if (downloads.isEmpty) return null;
    for (final download in downloads) {
      if (download.isPrimary) return download;
    }
    return downloads.first;
  }

  Uri? get resolvedUpdateUri =>
      primaryDownload?.downloadUri ?? updateUri ?? releaseUri;

  bool get hasUnsignedDownloads =>
      downloads.any((download) => !download.isSigned);

  AppUpdateUrgency urgencyFor(AppBuildIdentity current) {
    if (!enabled) return AppUpdateUrgency.none;
    if (_compareVersionAndBuild(
          current.version,
          current.buildNumber,
          minimumVersion,
          minimumBuildNumber,
        ) <
        0) {
      return AppUpdateUrgency.required;
    }
    if (_compareVersionAndBuild(
          current.version,
          current.buildNumber,
          latestVersion,
          latestBuildNumber,
        ) <
        0) {
      return AppUpdateUrgency.recommended;
    }
    return AppUpdateUrgency.none;
  }
}

@immutable
class AppUpdateManifest {
  const AppUpdateManifest({
    required this.generatedAt,
    required this.releaseNotesUri,
    required this.platforms,
    this.releaseTag,
    this.channel,
    this.isPrerelease = false,
    this.checksumsUri,
    this.changes = const <String>[],
  });

  factory AppUpdateManifest.fromJson(Map<String, dynamic> json) {
    if (json['schema_version'] != 1) {
      throw const FormatException('Unsupported update manifest schema');
    }
    final platformJson = json['platforms'];
    if (platformJson is! Map) {
      throw const FormatException('Update manifest is missing platforms');
    }
    final releaseTagRaw = (json['release_tag'] as String? ?? '').trim();
    final releaseTag = releaseTagRaw.isEmpty ? null : releaseTagRaw;
    final channelRaw = (json['channel'] as String? ?? '').trim().toLowerCase();
    final topChanges = _parseStringList(json['changes'], maxItems: 12);
    final releases = <String, AppPlatformRelease>{};
    for (final entry in platformJson.entries) {
      if (entry.key is! String || entry.value is! Map) continue;
      releases[entry.key as String] = AppPlatformRelease.fromJson(
        Map<String, dynamic>.from(entry.value as Map),
        fallbackReleaseTag: releaseTag,
        fallbackChanges: topChanges,
      );
    }
    final generatedAtRaw = json['generated_at'] as String?;
    return AppUpdateManifest(
      generatedAt: generatedAtRaw == null
          ? null
          : DateTime.tryParse(generatedAtRaw)?.toUtc(),
      releaseNotesUri: _secureUri(json['release_notes_url']),
      platforms: Map<String, AppPlatformRelease>.unmodifiable(releases),
      releaseTag: releaseTag,
      channel: channelRaw.isEmpty ? null : channelRaw,
      isPrerelease: json['prerelease'] == true,
      checksumsUri: _secureUri(json['checksums_url']),
      changes: topChanges,
    );
  }

  final DateTime? generatedAt;
  final Uri? releaseNotesUri;
  final Map<String, AppPlatformRelease> platforms;
  final String? releaseTag;
  final String? channel;
  final bool isPrerelease;
  final Uri? checksumsUri;
  final List<String> changes;
}

@immutable
class AppUpdateStatus {
  const AppUpdateStatus({
    required this.current,
    required this.release,
    required this.releaseNotesUri,
    required this.urgency,
    required this.checkedSuccessfully,
    required this.checkedAt,
    this.checksumsUri,
    this.sourceUri,
  });

  final AppBuildIdentity current;
  final AppPlatformRelease? release;
  final Uri? releaseNotesUri;
  final AppUpdateUrgency urgency;
  final bool checkedSuccessfully;
  final DateTime checkedAt;
  final Uri? checksumsUri;
  final Uri? sourceUri;

  bool get hasUpdate => urgency != AppUpdateUrgency.none && release != null;
  bool get isRequired => urgency == AppUpdateUrgency.required;
}

int _compareVersionAndBuild(
  AppSemanticVersion leftVersion,
  int leftBuild,
  AppSemanticVersion rightVersion,
  int rightBuild,
) {
  final versionComparison = leftVersion.compareTo(rightVersion);
  return versionComparison != 0
      ? versionComparison
      : leftBuild.compareTo(rightBuild);
}

int _nonNegativeInt(Object? value) {
  final parsed = switch (value) {
    final int number => number,
    final String text => int.tryParse(text),
    _ => null,
  };
  if (parsed == null || parsed < 0) {
    throw const FormatException('Build number must be non-negative');
  }
  return parsed;
}

Uri? _secureUri(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

List<String> _parseStringList(Object? value, {int maxItems = 12}) {
  if (value is! List) return const <String>[];
  final items = <String>[];
  for (final raw in value) {
    if (raw is! String) continue;
    final cleaned = raw.trim();
    if (cleaned.isEmpty) continue;
    items.add(cleaned.length > 240 ? '${cleaned.substring(0, 237)}...' : cleaned);
    if (items.length >= maxItems) break;
  }
  return List<String>.unmodifiable(items);
}

List<AppReleaseDownload> _parseDownloads(Object? value, {int maxItems = 12}) {
  if (value is! List) return const <AppReleaseDownload>[];
  final downloads = <AppReleaseDownload>[];
  for (final raw in value) {
    if (raw is! Map) continue;
    final parsed = AppReleaseDownload.tryFromJson(
      Map<String, dynamic>.from(raw),
    );
    if (parsed == null) continue;
    downloads.add(parsed);
    if (downloads.length >= maxItems) break;
  }
  return List<AppReleaseDownload>.unmodifiable(downloads);
}
