import 'package:flutter_test/flutter_test.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/watchlists/data/watchlist_alerts_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    WatchlistAlertsRepository.instance.resetForSignOut();
  });

  tearDown(() {
    WatchlistAlertsRepository.instance.resetForSignOut();
  });

  group('WatchlistAlertsRepository', () {
    test('does not lock loaded=true when fetchAll runs before auth hydration', () async {
      final repo = WatchlistAlertsRepository.instance;
      expect(repo.loaded, isFalse);

      final alerts = await repo.fetchAll();

      expect(alerts, isEmpty);
      expect(repo.alerts, isEmpty);
      expect(repo.loaded, isFalse);
      expect(repo.loading, isFalse);
      expect(repo.error, isNull);
    });

    test('enforces Free vs Basic/Pro price alert quotas', () {
      expect(WatchlistAlertsRepository.quotaForTier(AppTier.free), 3);
      expect(WatchlistAlertsRepository.quotaForTier(AppTier.premium), 50);
      expect(WatchlistAlertsRepository.quotaForTier(AppTier.enterprise), 50);
    });
  });
}
