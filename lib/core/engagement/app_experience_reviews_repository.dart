import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:alphajournal/core/config/env_config.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/update/app_update_service.dart';

/// Trigger source recorded on `public.app_experience_reviews`.
enum ReviewTriggerSource {
  auto2h('usage_2h'),
  manualHelp('settings_manual'),
  deepLink('notification_card'),
  milestone('milestone');

  const ReviewTriggerSource(this.wireValue);
  final String wireValue;
}

@immutable
class AppExperienceReview {
  const AppExperienceReview({
    this.id,
    required this.rating,
    this.tags = const <String>[],
    this.comment = '',
    required this.appVersion,
    this.buildNumber,
    required this.platform,
    this.activeMinutesAtPrompt = 0,
    this.storePromptLaunched = false,
    this.triggerSource = ReviewTriggerSource.auto2h,
    this.status = 'new',
    this.createdAt,
    this.updatedAt,
  });

  final String? id;
  final int rating;
  final List<String> tags;
  final String comment;
  final String appVersion;
  final String? buildNumber;
  final String platform;
  final int activeMinutesAtPrompt;
  final bool storePromptLaunched;
  final ReviewTriggerSource triggerSource;
  final String status;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory AppExperienceReview.fromMap(Map<String, dynamic> map) {
    final rawTags = map['tags'];
    final sourceRaw = map['trigger_source']?.toString() ?? 'usage_2h';
    final source = ReviewTriggerSource.values.firstWhere(
      (s) => s.wireValue == sourceRaw,
      orElse: () => ReviewTriggerSource.auto2h,
    );
    return AppExperienceReview(
      id: map['id']?.toString(),
      rating: (map['rating'] as num?)?.toInt().clamp(1, 5) ?? 5,
      tags: rawTags is List
          ? rawTags.map((e) => e.toString()).take(8).toList(growable: false)
          : const <String>[],
      comment: map['comment']?.toString() ?? '',
      appVersion: map['app_version']?.toString() ?? '',
      buildNumber: map['build_number']?.toString(),
      platform: map['platform']?.toString() ?? 'web',
      activeMinutesAtPrompt:
          (map['active_minutes_at_prompt'] as num?)?.toInt() ?? 0,
      storePromptLaunched: map['store_prompt_launched'] == true,
      triggerSource: source,
      status: map['status']?.toString() ?? 'new',
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? ''),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? ''),
    );
  }
}

/// Aggregated admin summary returned by `public.get_app_review_summary()`.
@immutable
class AppReviewAdminSummary {
  const AppReviewAdminSummary({
    this.totalReviews = 0,
    this.averageRating = 0,
    this.openLowRatings = 0,
    this.storePromptRate = 0,
    this.starCounts = const <int, int>{1: 0, 2: 0, 3: 0, 4: 0, 5: 0},
  });

  final int totalReviews;
  final double averageRating;
  final int openLowRatings;
  final double storePromptRate;
  final Map<int, int> starCounts;

  factory AppReviewAdminSummary.fromMap(Map<String, dynamic> map) {
    final rawCounts = map['distribution'] ?? map['star_counts'];
    final counts = <int, int>{1: 0, 2: 0, 3: 0, 4: 0, 5: 0};
    if (rawCounts is Map) {
      for (final entry in rawCounts.entries) {
        final star = int.tryParse(entry.key.toString());
        if (star != null && star >= 1 && star <= 5) {
          counts[star] = (entry.value as num?)?.toInt() ?? 0;
        }
      }
    }
    final total =
        ((map['total_count'] ?? map['total_reviews']) as num?)?.toInt() ?? 0;
    final storeLaunchedCount =
        (map['store_prompt_count'] as num?)?.toInt() ?? 0;
    final explicitRate = (map['store_prompt_rate'] as num?)?.toDouble();
    final derivedRate = explicitRate ??
        (total > 0 ? (storeLaunchedCount / total).clamp(0.0, 1.0) : 0.0);
    return AppReviewAdminSummary(
      totalReviews: total,
      averageRating: (map['average_rating'] as num?)?.toDouble() ?? 0.0,
      openLowRatings:
          ((map['low_rating_open'] ?? map['open_low_ratings']) as num?)
              ?.toInt() ??
          0,
      storePromptRate: derivedRate,
      starCounts: counts,
    );
  }
}

/// Handles reading/upserting `public.app_experience_reviews` and launching the
/// native Google Play / Apple App Store rating sheet without review gating.
class AppExperienceReviewsRepository {
  AppExperienceReviewsRepository._();

  static final AppExperienceReviewsRepository instance =
      AppExperienceReviewsRepository._();

  static const String androidPackageId = 'com.nk2552003.alphajournal';
  static final Uri playStoreUri = Uri.parse(
    'https://play.google.com/store/apps/details?id=$androidPackageId',
  );
  static final Uri webFallbackStoreUri = Uri.parse(
    'https://alphajournal.in/help',
  );
  static const MethodChannel _nativeChannel = MethodChannel(
    'com.nk2552003.alphajournal/notifications',
  );
  static const String _storePromptTimestampsKey =
      'aj_in_app_review_timestamps_v1';
  static const int maxNativeStorePromptsPerYear = 3;

  String get currentPlatform {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.macOS => 'macos',
      _ => 'web',
    };
  }

  /// User-facing store name for button labels (strictly shown equally to all
  /// star ratings `1★–5★`).
  String get storeDisplayName {
    if (kIsWeb) return 'Google Play';
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => 'App Store',
      _ => 'Play Store',
    };
  }

  Future<(String version, String build)> resolveBuildIdentity() async {
    try {
      final identity = await AppUpdateService.instance.currentIdentity();
      return (identity.version.toString(), identity.buildNumber.toString());
    } catch (_) {
      final semver = EnvConfig.appSemverVersion;
      return (
        semver.isNotEmpty ? semver : '1.0.0',
        EnvConfig.appBuildNumber,
      );
    }
  }

  /// Fetches the signed-in user's review for the current app version, if any.
  Future<AppExperienceReview?> fetchMyCurrentReview() async {
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return null;
    final (version, _) = await resolveBuildIdentity();
    try {
      final row = await client
          .from('app_experience_reviews')
          .select(
            'id,rating,tags,comment,app_version,build_number,platform,active_minutes_at_prompt,store_prompt_launched,trigger_source,status,created_at,updated_at',
          )
          .eq('user_id', user.id)
          .eq('app_version', version)
          .maybeSingle();
      if (row == null) return null;
      return AppExperienceReview.fromMap(row);
    } catch (_) {
      return null;
    }
  }

  /// Saves (upserts) the signed-in user's experience review for this version.
  Future<AppExperienceReview?> submitReview({
    required int rating,
    List<String> tags = const <String>[],
    String comment = '',
    required int activeMinutesAtPrompt,
    required bool storePromptLaunched,
    ReviewTriggerSource triggerSource = ReviewTriggerSource.auto2h,
  }) async {
    final clampedRating = rating.clamp(1, 5);
    final sanitizedTags = tags
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .take(8)
        .toList(growable: false);
    final sanitizedComment = comment.trim().length > 1000
        ? comment.trim().substring(0, 1000)
        : comment.trim();
    final (version, build) = await resolveBuildIdentity();

    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      return AppExperienceReview(
        rating: clampedRating,
        tags: sanitizedTags,
        comment: sanitizedComment,
        appVersion: version,
        buildNumber: build.isEmpty ? null : build,
        platform: currentPlatform,
        activeMinutesAtPrompt: activeMinutesAtPrompt,
        storePromptLaunched: storePromptLaunched,
        triggerSource: triggerSource,
      );
    }

    final parsedBuild = int.tryParse(build.trim()) ?? 0;
    final payload = <String, dynamic>{
      'user_id': user.id,
      'rating': clampedRating,
      'tags': sanitizedTags,
      'comment': sanitizedComment.isEmpty ? null : sanitizedComment,
      'app_version': version,
      'build_number': parsedBuild < 0 ? 0 : parsedBuild,
      'platform': currentPlatform,
      'active_minutes_at_prompt': activeMinutesAtPrompt.clamp(0, 1000000),
      'store_prompt_launched': storePromptLaunched,
      'trigger_source': triggerSource.wireValue,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };

    final row = await client
        .from('app_experience_reviews')
        .upsert(payload, onConflict: 'user_id,app_version')
        .select(
          'id,rating,tags,comment,app_version,build_number,platform,active_minutes_at_prompt,store_prompt_launched,trigger_source,status,created_at,updated_at',
        )
        .single();
    return AppExperienceReview.fromMap(row);
  }

  /// Launches the OS-native In-App Review dialog (respecting Apple's 3/365-day
  /// quota) or opens the store listing directly when requested / unavailable.
  ///
  /// Available equally for ALL star ratings (`1★–5★`) — zero review gating.
  Future<bool> launchStoreRating({bool preferNativeDialog = true}) async {
    if (!kIsWeb &&
        preferNativeDialog &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      try {
        final withinQuota = await _canRequestNativeStorePrompt();
        if (withinQuota) {
          final launched = await _nativeChannel.invokeMethod<bool>(
            'requestInAppReview',
          );
          if (launched == true) {
            await _recordNativeStorePrompt();
            return true;
          }
        }
      } catch (_) {
        // Fall through to direct store listing link.
      }
    }
    try {
      final Uri uri = (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
          ? playStoreUri
          : playStoreUri;
      if (await canLaunchUrl(uri)) {
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      if (await canLaunchUrl(webFallbackStoreUri)) {
        return await launchUrl(
          webFallbackStoreUri,
          mode: LaunchMode.externalApplication,
        );
      }
    } catch (_) {}
    return false;
  }

  Future<bool> _canRequestNativeStorePrompt() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cutoff = DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 365))
          .millisecondsSinceEpoch;
      final stamps = _readTimestamps(prefs).where((ms) => ms >= cutoff).toList();
      return stamps.length < maxNativeStorePromptsPerYear;
    } catch (_) {
      return true;
    }
  }

  Future<void> _recordNativeStorePrompt() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final cutoff = DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 365))
          .millisecondsSinceEpoch;
      final stamps = <int>[
        ..._readTimestamps(prefs).where((ms) => ms >= cutoff),
        nowMs,
      ];
      await prefs.setString(_storePromptTimestampsKey, jsonEncode(stamps));
    } catch (_) {}
  }

  List<int> _readTimestamps(SharedPreferences prefs) {
    final raw = prefs.getString(_storePromptTimestampsKey);
    if (raw == null || raw.isEmpty) return const <int>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<num>().map((n) => n.toInt()).toList();
      }
    } catch (_) {}
    return const <int>[];
  }

  /// Fetches the admin-only rating summary via `public.get_app_review_summary()`.
  /// Server-side RPC enforces `user_admin` role check via `SECURITY INVOKER`.
  Future<AppReviewAdminSummary?> fetchAdminSummary() async {
    final client = SupabaseConfig.client;
    if (client?.auth.currentUser == null) return null;
    try {
      final raw = await client!.rpc('get_app_review_summary');
      if (raw is Map<String, dynamic>) {
        return AppReviewAdminSummary.fromMap(raw);
      }
      if (raw is List && raw.isNotEmpty && raw.first is Map<String, dynamic>) {
        return AppReviewAdminSummary.fromMap(raw.first as Map<String, dynamic>);
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
