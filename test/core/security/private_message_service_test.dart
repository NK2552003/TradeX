import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/security/message_cipher.dart';
import 'package:alphajournal/core/security/private_message_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'unverified cache does not unlock and wrong passphrase is strictly rejected',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      const userId = '11111111-2222-3333-4444-555555555555';
      const email = 'trader@example.test';
      const correctPassphrase = 'correct-horse-battery-staple-2026';

      // Prepare a real encrypted message_identities row for userId.
      final cipher = MessageCipher();
      final identityPair = await cipher.newIdentity();
      final realSeed = await identityPair.extractPrivateKeyBytes();
      final realPublic = base64Encode(
        (await identityPair.extractPublicKey()).bytes,
      );
      final realSigning = base64Encode(
        (await cipher.signingPublicKey(identityPair)).bytes,
      );
      final saltBytes = List<int>.generate(32, (i) => i + 7);
      final recoveryKey = await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 600000,
        bits: 256,
      ).deriveKey(
        secretKey: SecretKey(utf8.encode(correctPassphrase)),
        nonce: saltBytes,
      );
      final backup = await cipher.seal(
        realSeed,
        recoveryKey,
        'recovery/$userId',
      );

      // Seed FlutterSecureStorage with a WRONG 32-byte key to simulate stale
      // cross-device or corrupted cache.
      final wrongSeed = List<int>.filled(32, 99);
      FlutterSecureStorage.setMockInitialValues(<String, String>{
        'alphajournal.e2ee.https://mock.example.test.$userId': base64Encode(
          wrongSeed,
        ),
      });

      String jwtPart(Map<String, Object> value) =>
          base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
      final header = jwtPart({'alg': 'HS256'});
      final payload = jwtPart({
        'sub': userId,
        'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      });

      await http.runWithClient(
        () async {
          await SupabaseConfig.initialize(
            customUrl: 'https://mock.example.test',
            customKey: 'synthetic-frontend-test-key',
          );
          addTearDown(() async {
            await PrivateMessageService.clearLocalUnlockCache(userId: userId);
            await Supabase.instance.dispose();
          });

          await SupabaseConfig.client!.auth.signInWithPassword(
            email: email,
            password: 'account-password',
          );

          final service = PrivateMessageService.instance;
          await PrivateMessageService.clearLocalUnlockCache(userId: userId);
          // Re-plant wrong seed into secure storage after clear.
          await service.storage.write(
            key: 'alphajournal.e2ee.https://mock.example.test.$userId',
            value: base64Encode(wrongSeed),
          );

          // 1. warmFromCache loads candidate bytes but MUST NOT unlock before
          // cryptographic verification against message_identities.
          final warmed = await service.warmFromCache();
          expect(warmed, isTrue);
          expect(service.isLocallyUnlockedFast, isFalse);

          // 2. checkStatus rejects and purges the mismatched cached seed.
          final status = await service.checkStatus();
          expect(status.hasIdentity, isTrue);
          expect(status.unlocked, isFalse);
          expect(service.isLocallyUnlockedFast, isFalse);

          // 3. Wrong passphrase MUST throw StateError and stay locked.
          await expectLater(
            () => service.unlock('totally-wrong-passphrase-12345'),
            throwsA(isA<StateError>()),
          );
          expect(service.isLocallyUnlockedFast, isFalse);

          // 4. Correct passphrase unlocks and verifies public + signing keys.
          await service.unlock(correctPassphrase);
          expect(service.isLocallyUnlockedFast, isTrue);

          final verifiedStatus = await service.checkStatus();
          expect(verifiedStatus.unlocked, isTrue);
          expect(verifiedStatus.hasIdentity, isTrue);
        },
        () => MockClient((request) async {
          final Object response = switch (request.url.path) {
            '/auth/v1/token' => {
              'access_token': '$header.$payload.synthetic',
              'refresh_token': 'synthetic-refresh-token',
              'token_type': 'bearer',
              'user': {'id': userId, 'email': email},
            },
            '/rest/v1/message_identities' => {
              'user_id': userId,
              'public_key': realPublic,
              'signing_key': realSigning,
              'salt': base64Encode(saltBytes),
              'backup': backup,
            },
            _ => fail('Unexpected E2EE test path ${request.url.path}'),
          };
          return http.Response(
            jsonEncode(response),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
    },
  );
}
