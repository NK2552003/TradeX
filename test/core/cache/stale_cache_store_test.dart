import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/cache/fresh_launch_coordinator.dart';
import 'package:alphajournal/core/cache/stale_cache_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FreshLaunchCoordinator.instance.resetForTest();
  });

  tearDown(() {
    FreshLaunchCoordinator.instance.resetForTest();
  });

  group('StaleCacheStore', () {
    test('persists and hydrates typed envelopes with actor isolation', () async {
      final now = DateTime.utc(2026, 12, 2, 10, 0, 0);
      final watermark = DateTime.utc(2026, 12, 2, 9, 55, 0);

      final wrote = await StaleCacheStore.write(
        'community_feed',
        actor: 'user-a',
        data: <String, dynamic>{'count': 42, 'label': 'AlphaJournal'},
        watermark: watermark,
        now: now,
      );
      expect(wrote, isTrue);

      final hydrated = await StaleCacheStore.read<Map<String, dynamic>>(
        'community_feed',
        actor: 'user-a',
        decode: (raw) => Map<String, dynamic>.from(raw as Map),
        now: now.add(const Duration(minutes: 1)),
      );
      expect(hydrated, isNotNull);
      expect(hydrated!.data['count'], 42);
      expect(hydrated.watermark, watermark);
      expect(
        hydrated.isFresh(
          const Duration(minutes: 2),
          now: now.add(const Duration(minutes: 1)),
        ),
        isTrue,
      );
      expect(
        hydrated.isFresh(
          const Duration(minutes: 2),
          now: now.add(const Duration(minutes: 5)),
        ),
        isFalse,
      );
      expect(
        hydrated.isUsableStale(
          const Duration(days: 7),
          now: now.add(const Duration(hours: 12)),
        ),
        isTrue,
      );

      // Different actor cannot read user-a's cached envelope.
      final otherActor = await StaleCacheStore.read<Map<String, dynamic>>(
        'community_feed',
        actor: 'user-b',
        decode: (raw) => Map<String, dynamic>.from(raw as Map),
        now: now,
      );
      expect(otherActor, isNull);
    });

    test('expires entries older than maxAge and rejects version mismatch', () async {
      final t0 = DateTime.utc(2026, 12, 1, 0, 0, 0);
      await StaleCacheStore.write(
        'notes',
        actor: 'user-a',
        data: <String>['n1'],
        version: 1,
        now: t0,
      );

      final wrongVersion = await StaleCacheStore.read<List<dynamic>>(
        'notes',
        actor: 'user-a',
        decode: (raw) => raw as List<dynamic>,
        expectedVersion: 2,
        now: t0.add(const Duration(minutes: 1)),
      );
      expect(wrongVersion, isNull);

      final expired = await StaleCacheStore.read<List<dynamic>>(
        'notes',
        actor: 'user-a',
        decode: (raw) => raw as List<dynamic>,
        maxAge: const Duration(hours: 1),
        now: t0.add(const Duration(hours: 2)),
      );
      expect(expired, isNull);
    });

    test('guards against oversized payloads', () async {
      final huge = List<String>.filled(20000, '0123456789abcdef').join();
      final wrote = await StaleCacheStore.write(
        'oversized',
        actor: 'user-a',
        data: huge,
        maxBytes: 1024,
      );
      expect(wrote, isFalse);
    });

    test('manages throttle windows and recent-ID LRU sets across restarts', () async {
      final t0 = DateTime.utc(2026, 12, 2, 10, 0, 0);

      expect(
        await StaleCacheStore.isThrottleWindowActive(
          'device_session',
          const Duration(hours: 6),
          actor: 'user-a',
          now: t0,
        ),
        isFalse,
      );

      await StaleCacheStore.markThrottleWindow(
        'device_session',
        actor: 'user-a',
        now: t0,
      );

      expect(
        await StaleCacheStore.isThrottleWindowActive(
          'device_session',
          const Duration(hours: 6),
          actor: 'user-a',
          now: t0.add(const Duration(hours: 2)),
        ),
        isTrue,
      );
      expect(
        await StaleCacheStore.isThrottleWindowActive(
          'device_session',
          const Duration(hours: 6),
          actor: 'user-a',
          now: t0.add(const Duration(hours: 7)),
        ),
        isFalse,
      );

      await StaleCacheStore.addToRecentIdSet(
        'community_viewed_posts',
        const <String>['p1', 'p2', 'p3'],
        actor: 'user-a',
        now: t0,
      );
      final loaded = await StaleCacheStore.readRecentIdSet(
        'community_viewed_posts',
        actor: 'user-a',
        now: t0.add(const Duration(hours: 1)),
      );
      expect(loaded, containsAll(<String>['p1', 'p2', 'p3']));

      // Expired after 24h TTL.
      final pruned = await StaleCacheStore.readRecentIdSet(
        'community_viewed_posts',
        actor: 'user-a',
        maxAge: const Duration(hours: 24),
        now: t0.add(const Duration(hours: 25)),
      );
      expect(pruned, isEmpty);

      await StaleCacheStore.clearForActor('user-a');
      expect(
        await StaleCacheStore.isThrottleWindowActive(
          'device_session',
          const Duration(hours: 6),
          actor: 'user-a',
          now: t0.add(const Duration(minutes: 5)),
        ),
        isFalse,
      );
    });
  });

  group('FreshLaunchCoordinator & fresh-open invalidation', () {
    test(
      'invalidates pre-launch cache freshness while preserving offline fallback and post-launch warm resumes',
      () async {
        final preLaunchAt = DateTime.utc(2026, 12, 22, 10, 0, 0);
        final launchAt = DateTime.utc(2026, 12, 22, 10, 0, 30);
        final postLaunchSyncAt = DateTime.utc(2026, 12, 22, 10, 0, 35);
        final warmResumeAt = DateTime.utc(2026, 12, 22, 10, 1, 0);

        await StaleCacheStore.write(
          'notes',
          actor: 'user-a',
          data: <String>['cached-note'],
          now: preLaunchAt,
        );
        await StaleCacheStore.markThrottleWindow(
          'privacy_settings_sync',
          actor: 'user-a',
          now: preLaunchAt,
        );
        await StaleCacheStore.markThrottleWindow(
          'device_session_register:sid-1',
          actor: 'user-a',
          now: preLaunchAt,
        );

        // Cold/fresh open marks the launch boundary.
        FreshLaunchCoordinator.instance.resetForTest(
          isFreshLaunch: true,
          freshLaunchAt: launchAt,
        );

        // Pre-launch entry is still readable (offline fallback), yet NOT fresh.
        final preLaunchEnvelope = await StaleCacheStore.read<List<dynamic>>(
          'notes',
          actor: 'user-a',
          decode: (raw) => raw as List<dynamic>,
          now: launchAt,
        );
        expect(preLaunchEnvelope, isNotNull);
        expect(preLaunchEnvelope!.data, <String>['cached-note']);
        expect(
          preLaunchEnvelope.isUsableStale(
            const Duration(days: 7),
            now: launchAt,
          ),
          isTrue,
        );
        expect(
          preLaunchEnvelope.isFresh(
            const Duration(minutes: 5),
            now: launchAt,
          ),
          isFalse,
        );

        // Read-sync throttles expire on fresh open, whereas write-heartbeat
        // throttles with respectFreshLaunch: false remain active.
        expect(
          await StaleCacheStore.isThrottleWindowActive(
            'privacy_settings_sync',
            const Duration(minutes: 30),
            actor: 'user-a',
            now: launchAt,
          ),
          isFalse,
        );
        expect(
          await StaleCacheStore.isThrottleWindowActive(
            'device_session_register:sid-1',
            const Duration(hours: 6),
            actor: 'user-a',
            now: launchAt,
            respectFreshLaunch: false,
          ),
          isTrue,
        );

        // After the page fetches fresh data during this session, returning from
        // OS Recents / recent windows keeps the entry fresh (no redundant reload).
        await StaleCacheStore.write(
          'notes',
          actor: 'user-a',
          data: <String>['fresh-note'],
          now: postLaunchSyncAt,
        );
        final refreshedEnvelope = await StaleCacheStore.read<List<dynamic>>(
          'notes',
          actor: 'user-a',
          decode: (raw) => raw as List<dynamic>,
          now: warmResumeAt,
        );
        expect(refreshedEnvelope, isNotNull);
        expect(
          refreshedEnvelope!.isFresh(
            const Duration(minutes: 5),
            now: warmResumeAt,
          ),
          isTrue,
        );
      },
    );

    test(
      'classifies fresh web opens vs recent windows / back-forward restores accurately',
      () {
        // Fresh new tab/window click -> refresh automatically.
        expect(
          FreshLaunchCoordinator.classifyWebLaunch(
            navigationType: 'navigate',
            hasActiveWindowToken: false,
          ),
          isTrue,
        );
        // Explicit browser reload -> refresh automatically.
        expect(
          FreshLaunchCoordinator.classifyWebLaunch(
            navigationType: 'reload',
            hasActiveWindowToken: true,
          ),
          isTrue,
        );
        // Returning via browser back/forward history (recent window) -> keep warm.
        expect(
          FreshLaunchCoordinator.classifyWebLaunch(
            navigationType: 'back_forward',
            hasActiveWindowToken: false,
          ),
          isFalse,
        );
        // Already-open active browser window -> keep warm.
        expect(
          FreshLaunchCoordinator.classifyWebLaunch(
            navigationType: 'navigate',
            hasActiveWindowToken: true,
          ),
          isFalse,
        );
      },
    );
  });
}
