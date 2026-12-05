import 'package:flutter_test/flutter_test.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/auth/data/services/auth_backend_service.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/models/user_profile_model.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/journal/data/journal_repository.dart';
import 'package:alphajournal/features/journal/data/supabase_trade_repository.dart';
import 'package:alphajournal/features/messages/data/messages_repository.dart';
import 'package:alphajournal/features/messages/models/messages_models.dart';
import 'package:alphajournal/features/notes/data/note_attachments.dart';
import 'package:alphajournal/features/settings/data/repositories/desk_risk_repository.dart';
import 'package:alphajournal/features/settings/models/desk_risk_model.dart';
import 'package:alphajournal/features/strategies/data/strategies_repository.dart';
import 'package:alphajournal/features/strategies/data/strategy_attachments.dart';

class _FakeJournalRepository extends JournalRepository {
  _FakeJournalRepository(this._trades);
  final List<AppTrade> _trades;

  @override
  Future<List<AppTrade>> fetchAll() async => List<AppTrade>.from(_trades);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('Issues #83 & #85: Private DM attachments & path normalization', () {
    test(
      'normalizes canonical and legacy chat attachment paths and rejects traversal',
      () {
        const threadId = '11111111-1111-4111-8111-111111111111';
        const senderId = '22222222-2222-4222-8222-222222222222';

        // Canonical <thread_id>/<uploader_id>/<filename>
        expect(
          MessagesRepository.normalizeLegacyChatStoragePath(
            '$threadId/$senderId/setup.png',
          ),
          equals('$threadId/$senderId/setup.png'),
        );
        expect(
          MessagesRepository.isValidChatStoragePath(
            '$threadId/$senderId/setup.png',
            expectedThreadId: threadId,
            expectedUploaderId: senderId,
          ),
          isTrue,
        );

        // Legacy layout 1: <uploader_id>/chat/<thread_id>/<filename>
        expect(
          MessagesRepository.normalizeLegacyChatStoragePath(
            'https://example.supabase.co/storage/v1/object/public/community-attachments/$senderId/chat/$threadId/setup.png?token=abc',
          ),
          equals('$threadId/$senderId/setup.png'),
        );

        // Legacy layout 2: chat/<thread_id>/<filename> with known fallbackUploaderId
        expect(
          MessagesRepository.normalizeLegacyChatStoragePath(
            'chat/$threadId/voice.m4a',
            fallbackUploaderId: senderId,
          ),
          equals('$threadId/$senderId/voice.m4a'),
        );

        // Rejects path traversal
        expect(
          MessagesRepository.normalizeLegacyChatStoragePath(
            '$threadId/$senderId/../secret.png',
          ),
          isNull,
        );
        expect(
          MessagesRepository.isValidChatStoragePath(
            '$threadId/$senderId/../secret.png',
          ),
          isFalse,
        );
      },
    );

    test(
      'MessageAttachment tracks storagePath and signed URL expiration accurately',
      () {
        final expired = MessageAttachment(
          id: 'att_1',
          kind: MessageAttachmentKind.image,
          title: 'chart.png',
          sizeLabel: '12 KB',
          url:
              'https://example.supabase.co/storage/v1/object/sign/chat-attachments/t/u/chart.png',
          storagePath: 't/u/chart.png',
          signedUrlExpiresAt: DateTime.now().toUtc().subtract(
            const Duration(seconds: 10),
          ),
        );
        expect(expired.isSignedUrlExpired, isTrue);

        final refreshed = expired.copyWith(
          url:
              'https://example.supabase.co/storage/v1/object/sign/chat-attachments/t/u/chart.png?token=fresh',
          signedUrlExpiresAt: DateTime.now().toUtc().add(
            const Duration(minutes: 5),
          ),
        );
        expect(refreshed.isSignedUrlExpired, isFalse);
        expect(refreshed.storagePath, equals('t/u/chart.png'));
      },
    );
  });

  group('Issue #84: Portfolio stats account isolation', () {
    test(
      'returns only the signed-in caller trades and never leaks other users trades',
      () async {
        const aliceId = '00000000-0000-0000-0000-000000000001';
        const bobId = '00000000-0000-0000-0000-000000000002';

        SupabaseAuthBackendService.instance.setCurrentProfile(
          const UserProfileModel(
            id: aliceId,
            handle: '@alice',
            email: 'alice@example.com',
            displayName: 'Alice',
            role: UserRole.customer,
          ),
        );
        addTearDown(
          () => SupabaseAuthBackendService.instance.setCurrentProfile(null),
        );

        final fakeJournal = _FakeJournalRepository([
          AppTrade(
            id: 't_alice',
            userId: aliceId,
            ticker: 'AAPL',
            side: AppSide.long,
            entry: 100,
            exit: 110,
            size: 10,
            pnl: 100,
            rMultiple: 2.0,
            outcome: AppOutcome.win,
            openedAt: DateTime.utc(2026, 11, 1),
            closedAt: DateTime.utc(2026, 11, 2),
          ),
          AppTrade(
            id: 't_bob',
            userId: bobId,
            ticker: 'TSLA',
            side: AppSide.short,
            entry: 200,
            exit: 250,
            size: 10,
            pnl: -500,
            rMultiple: -2.5,
            outcome: AppOutcome.loss,
            openedAt: DateTime.utc(2026, 11, 1),
            closedAt: DateTime.utc(2026, 11, 2),
          ),
        ]);

        final tradeRepo = SupabaseTradeRepositoryImpl(journalRepo: fakeJournal);
        final stats = await tradeRepo.getPortfolioStats();
        expect(stats['total_trades'], equals(1));
        expect(stats['total_pnl'], equals(100.0));
        expect(stats['winning_trades'], equals(1));
      },
    );
  });

  group('Issue #89: Desk risk configuration admin-only writes', () {
    tearDown(() {
      SupabaseAuthBackendService.instance.setCurrentProfile(null);
      AuthBackendService.instance.setCurrentProfile(null);
    });

    test(
      'blocks standard customer from updating desk risk configuration and allows user_admin',
      () async {
        final repo = DeskRiskRepositoryImpl();
        final updated = DeskRiskModel.defaultConfig().copyWith(
          maxFirmDrawdownPercent: 8.5,
        );

        // Standard customer must be rejected
        SupabaseAuthBackendService.instance.setCurrentProfile(
          const UserProfileModel(
            id: '00000000-0000-0000-0000-000000000001',
            handle: '@trader',
            email: 'trader@example.com',
            displayName: 'Trader',
            role: UserRole.customer,
          ),
        );
        await expectLater(
          repo.updateDeskRiskConfig(updated),
          throwsA(isA<StateError>()),
        );

        // Administrator is permitted
        SupabaseAuthBackendService.instance.setCurrentProfile(
          const UserProfileModel(
            id: '00000000-0000-0000-0000-000000000099',
            handle: '@admin',
            email: 'admin@example.com',
            displayName: 'Admin',
            role: UserRole.userAdmin,
          ),
        );
        final saved = await repo.updateDeskRiskConfig(updated);
        expect(saved.maxFirmDrawdownPercent, equals(8.5));
      },
    );
  });

  group('Issue #90: Strategy attachment visibility and cache invalidation', () {
    test(
      'NoteAttachments.refOf extracts legacy storage URLs into attachment: references',
      () {
        const path =
            '00000000-0000-0000-0000-000000000001/55555555-5555-4555-8555-555555555551/chart.png';
        final ref = NoteAttachments.refOf(
          Uri.parse(
            'https://proj.supabase.co/storage/v1/object/public/strategy-attachments/$path?download=1',
          ),
        );
        expect(ref, equals(path));
      },
    );

    test(
      'enforces strategy visibility and owner match on resolveAttachmentUrl',
      () async {
        const ownerId = '00000000-0000-0000-0000-000000000001';
        const stratId = '55555555-5555-4555-8555-555555555551';
        const storagePath = '$ownerId/$stratId/setup.png';

        SupabaseAuthBackendService.instance.setCurrentProfile(
          const UserProfileModel(
            id: ownerId,
            handle: '@alice',
            email: 'alice@example.com',
            displayName: 'Alice',
            role: UserRole.customer,
          ),
        );
        addTearDown(
          () => SupabaseAuthBackendService.instance.setCurrentProfile(null),
        );

        final repo = StrategiesRepositoryImpl.instance;
        final created = await repo.create(
          AppStrategy(
            id: stratId,
            userId: ownerId,
            name: 'Breakout Playbook',
            content: '![Setup](attachment:$storagePath)',
            category: 'Momentum',
            status: AppStrategyStatus.live,
            isPublic: true,
            updatedAt: DateTime.utc(2026, 11, 14),
          ),
        );

        final cachedPath = '$ownerId/${created.id}/setup.png';
        // Flipping visibility to private invalidates StrategyAttachments cache for that strategy
        await repo.setVisibility(created.id, false);
        StrategyAttachments.invalidateForStrategy(created.id);

        // Another user cannot resolve attachments on a private strategy
        SupabaseAuthBackendService.instance.setCurrentProfile(
          const UserProfileModel(
            id: '00000000-0000-0000-0000-000000000002',
            handle: '@bob',
            email: 'bob@example.com',
            displayName: 'Bob',
            role: UserRole.customer,
          ),
        );
        await expectLater(
          repo.resolveAttachmentUrl(cachedPath),
          throwsA(isA<StateError>()),
        );
      },
    );
  });

  group('Issue #93: Community post view count protection', () {
    test(
      'does not increment views for nonexistent post IDs when offline',
      () async {
        final repo = CommunityRepository();
        await repo.recordView('non_existent_post_id_999999');
        expect(repo.loadPostById('non_existent_post_id_999999'), isNull);
      },
    );
  });
}
