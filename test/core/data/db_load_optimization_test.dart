import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/data/account_access_repository.dart';
import 'package:alphajournal/core/data/owned_record_writer.dart';
import 'package:alphajournal/features/copilot/data/cloud_workspace_store.dart';
import 'package:alphajournal/features/copilot/data/supabase_copilot_api.dart';
import 'package:alphajournal/features/market_data/data/asset_market_repository.dart';
import 'package:alphajournal/features/public_site/data/public_site_repository.dart';

void main() {
  test(
    'AssetMarketRepository.getSpark coalesces concurrent symbols into one IN query and caches results',
    () async {
      final requests = <Uri>[];
      final client = SupabaseClient(
        'https://example.test',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            jsonEncode([
              {'ticker': 'AAPL', 'date': '2026-11-05', 'close': 102},
              {'ticker': 'AAPL', 'date': '2026-11-04', 'close': 100},
              {'ticker': 'MSFT', 'date': '2026-11-05', 'close': 410},
              {'ticker': 'MSFT', 'date': '2026-11-04', 'close': 405},
              {'ticker': 'NVDA', 'date': '2026-11-05', 'close': 140},
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);

      final repo = AssetMarketRepository(client: client, enableDiskCache: false);
      final results = await Future.wait([
        repo.getSpark('AAPL'),
        repo.getSpark('MSFT'),
        repo.getSpark('NVDA'),
      ]);

      expect(requests.length, 1);
      expect(requests.single.queryParameters['ticker'], startsWith('in.('));
      expect(results[0], [100.0, 102.0]);
      expect(results[1], [405.0, 410.0]);
      expect(results[2], [140.0]);

      // Subsequent reads hit memory cache without extra DB requests.
      expect(await repo.getSpark('AAPL'), [100.0, 102.0]);
      expect(requests.length, 1);
    },
  );

  test(
    'DatabasePublicSiteRepository caches pricing catalogue and returns defensive copies',
    () async {
      var hits = 0;
      final client = SupabaseClient(
        'https://example.test',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          hits++;
          return http.Response(
            jsonEncode({
              'catalogue': {
                'plans': [
                  {'id': 'tier_free', 'tier': 'free', 'name': 'Free'},
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);

      final repo = DatabasePublicSiteRepository(client);
      final first = await repo.pricing();
      first['plans'] = [];
      final second = await repo.pricing();

      expect(hits, 1);
      expect((second['plans'] as List).length, 1);
    },
  );

  test(
    'SupabaseCopilotApi.getWorkspaceIfChanged skips encrypted state download when revision is unchanged',
    () async {
      final requests = <Uri>[];
      var revision = 4;
      var decryptCount = 0;
      final mockHttp = MockClient((request) async {
        requests.add(request.url);
        if (request.url.queryParameters['select'] == 'revision') {
          return http.Response(
            jsonEncode([
              {'revision': revision},
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response(
          jsonEncode([
            {
              'revision': revision,
              'state': {'encrypted': 'ciphertext-v$revision'},
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });
      addTearDown(mockHttp.close);

      final api = SupabaseCopilotApi(
        client: mockHttp,
        store: () => CloudWorkspaceStore(
          url: 'https://example.test',
          key: 'test-key',
          token: 'token',
          owner: 'user-1',
          client: mockHttp,
          decryptState: (_) async {
            decryptCount++;
            return jsonEncode({'threads': [], 'settings': {}, 'pages': []});
          },
          encryptState: (plain) async => plain,
        ),
      );

      await api.getWorkspace();
      expect(decryptCount, 1);

      // Quiet poll with unchanged revision returns null without reading/decrypting state.
      expect(await api.getWorkspaceIfChanged(), isNull);
      expect(decryptCount, 1);
      expect(requests.last.queryParameters['select'], 'revision');

      // When revision bumps, state is reloaded and decrypted.
      revision = 5;
      final refreshed = await api.getWorkspaceIfChanged();
      expect(refreshed, isNotNull);
      expect(decryptCount, 2);
    },
  );

  test(
    'AccountAccessRepository caches access within TTL and throttles duplicate destination activity RPCs',
    () async {
      var accessHits = 0;
      var activityHits = 0;
      final fakeJwt =
          'eyJhbGciOiJIUzI1NiJ9.'
          '${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-1', 'exp': 4102444800})))}'
          '.sig';
      final client = SupabaseClient(
        'https://example.test',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/auth/v1/token')) {
            return http.Response(
              jsonEncode({
                'access_token': fakeJwt,
                'token_type': 'bearer',
                'expires_in': 3600,
                'expires_at': 4102444800,
                'refresh_token': 'refresh',
                'user': {
                  'id': 'u-1',
                  'aud': 'authenticated',
                  'role': 'authenticated',
                  'email': 'trader@alphajournal.in',
                  'app_metadata': {},
                  'user_metadata': {},
                  'created_at': '2026-01-01T00:00:00Z',
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          if (request.url.path.endsWith('/rpc/get_my_admin_access')) {
            accessHits++;
            return http.Response(
              jsonEncode({
                'user_id': 'u-1',
                'status': 'active',
                'role': 'customer',
                'tier': 'enterprise',
                'features': {'ai': true},
              }),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          if (request.url.path.endsWith('/rpc/record_account_activity')) {
            activityHits++;
            return http.Response('', 204, request: request);
          }
          return http.Response('{}', 200, request: request);
        }),
      );
      addTearDown(client.dispose);

      await client.auth.signInWithPassword(
        email: 'trader@alphajournal.in',
        password: 'test-password',
      );

      final repo = AccountAccessRepository(client: client);
      await repo.load();
      await repo.load();
      expect(accessHits, 1);

      repo.invalidateCache();
      await repo.load();
      expect(accessHits, 2);

      await repo.recordDestination('community');
      await repo.recordDestination('community');
      expect(activityHits, 1);

      await repo.recordDestination('markets');
      expect(activityHits, 2);
    },
  );

  test(
    'OwnedRecordWriter.update requests minimal id column while preserving owner filter',
    () async {
      final requests = <http.Request>[];
      final client = SupabaseClient(
        'https://example.test',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({'id': 'rec-1'}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);

      final writer = OwnedRecordWriter(
        client: client,
        actorId: 'owner-1',
      );
      await writer.update('trader_notes', 'rec-1', {'title': 'Updated'});

      expect(requests.single.url.queryParameters['select'], 'id');
      expect(requests.single.url.queryParameters['user_id'], 'eq.owner-1');
      expect(requests.single.url.queryParameters['id'], 'eq.rec-1');
    },
  );
}
