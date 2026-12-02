import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alphajournal/core/security/message_cipher.dart';
import 'package:alphajournal/core/security/private_message_service.dart';

void main() {
  final cipher = MessageCipher();
  test(
    'only intended recipients can read; sender, context and tampering are authenticated',
    () async {
      final alice = await cipher.newIdentity();
      final bob = await cipher.newIdentity();
      final eve = await cipher.newIdentity();
      final alicePublic = await alice.extractPublicKey();
      final signingKey = await cipher.signingPublicKey(alice);
      final ciphertext = await cipher.encrypt(
        'private attachment and text',
        context: 'chat/thread/message',
        sender: 'alice',
        identity: alice,
        recipients: {'alice': alicePublic, 'bob': await bob.extractPublicKey()},
      );
      expect(ciphertext, isNot(contains('private attachment')));
      Future<String> read(
        String text, {
        String context = 'chat/thread/message',
        String sender = 'alice',
        SimpleKeyPair? key,
      }) => cipher.decrypt(
        text,
        context: context,
        sender: sender,
        recipient: 'bob',
        identity: key ?? bob,
        senderKey: alicePublic,
        signingKey: signingKey,
      );
      expect(await read(ciphertext), 'private attachment and text');
      expect(
        await cipher.decrypt(
          ciphertext,
          context: 'chat/thread/message',
          sender: 'alice',
          recipient: 'alice',
          identity: alice,
          senderKey: alicePublic,
          signingKey: signingKey,
        ),
        'private attachment and text',
      );
      final restoredBob = await X25519().newKeyPairFromSeed(
        await bob.extractPrivateKeyBytes(),
      );
      expect(
        await read(ciphertext, key: restoredBob),
        'private attachment and text',
      );
      final forged = await cipher.encrypt(
        'forged by recipient',
        context: 'chat/thread/message',
        sender: 'alice',
        identity: bob,
        recipients: {'alice': alicePublic, 'bob': await bob.extractPublicKey()},
      );
      await expectLater(read(forged), throwsA(isA<FormatException>()));
      await expectLater(
        read(ciphertext, context: 'chat/other/message'),
        throwsA(anything),
      );
      await expectLater(read(ciphertext, sender: 'eve'), throwsA(anything));
      await expectLater(read(ciphertext, key: eve), throwsA(anything));
      final data = jsonDecode(
        utf8.decode(
          base64Decode(ciphertext.substring(MessageCipher.prefix.length)),
        ),
      );
      final inner = jsonDecode(
        utf8.decode(base64Decode(data['data'] as String)),
      );
      final bytes = base64Decode(inner['payload']['c'] as String);
      bytes[0] ^= 1;
      inner['payload']['c'] = base64Encode(bytes);
      data['data'] = base64Encode(utf8.encode(jsonEncode(inner)));
      await expectLater(
        read(
          MessageCipher.prefix + base64Encode(utf8.encode(jsonEncode(data))),
        ),
        throwsA(anything),
      );
    },
  );
  test(
    'fresh nonces produce different ciphertext for repeated messages',
    () async {
      final pair = await cipher.newIdentity();
      Future<String> encrypt() async => cipher.encrypt(
        'same',
        context: 'chat/t/m',
        sender: 'a',
        identity: pair,
        recipients: {'a': await pair.extractPublicKey()},
      );
      expect(await encrypt(), isNot(await encrypt()));
    },
  );
  test('recovery fails with a wrong key or different owner', () async {
    final key = await AesGcm.with256bits().newSecretKey();
    final backup = await cipher.seal([1, 2, 3], key, 'recovery/alice');
    expect(await cipher.open(backup, key, 'recovery/alice'), [1, 2, 3]);
    await expectLater(
      cipher.open(backup, key, 'recovery/bob'),
      throwsA(anything),
    );
    await expectLater(
      cipher.open(
        backup,
        await AesGcm.with256bits().newSecretKey(),
        'recovery/alice',
      ),
      throwsA(anything),
    );
  });

  test(
    'newIdentity yields clamped bytes so signing keys survive seed reload',
    () async {
      final identity = await cipher.newIdentity();
      final seed = await identity.extractPrivateKeyBytes();
      final reloaded = await X25519().newKeyPairFromSeed(seed);
      expect(
        (await cipher.signingPublicKey(reloaded)).bytes,
        (await cipher.signingPublicKey(identity)).bytes,
      );
    },
  );

  test(
    'identityFromSeedBytes preserves unclamped WebCrypto seeds and decryptWithKeys recovers self rows',
    () async {
      // Unclamped scalar bits mimic BrowserX25519 jwk.d bytes saved prior to clamping fix.
      final unclampedSeed = List<int>.generate(32, (i) => i + 1);
      final clamped = await X25519().newKeyPairFromSeed(unclampedSeed);
      final rawRestored = await cipher.identityFromSeedBytes(unclampedSeed);
      final publishedPublic = await rawRestored.extractPublicKey();
      final publishedSigning = await cipher.signingPublicKey(rawRestored);
      expect(
        (await cipher.signingPublicKey(clamped)).bytes,
        isNot(publishedSigning.bytes),
      );

      final normalSelfCiphertext = await cipher.encrypt(
        'hello from raw seed',
        context: 'workspace/alice',
        sender: 'alice',
        identity: rawRestored,
        recipients: {'alice': publishedPublic},
      );
      expect(
        await PrivateMessageService().decryptWithKeys(
          normalSelfCiphertext,
          context: 'workspace/alice',
          user: 'alice',
          sender: 'alice',
          identity: rawRestored,
          senderPublicKey: publishedPublic,
          senderSigningKey: publishedSigning,
        ),
        'hello from raw seed',
      );

      final skewedSelfCiphertext = await cipher.encrypt(
        'written before fix',
        context: 'workspace/alice',
        sender: 'alice',
        identity: clamped,
        recipients: {'alice': publishedPublic},
      );
      expect(
        await PrivateMessageService().decryptWithKeys(
          skewedSelfCiphertext,
          context: 'workspace/alice',
          user: 'alice',
          sender: 'alice',
          identity: rawRestored,
          senderPublicKey: publishedPublic,
          senderSigningKey: publishedSigning,
        ),
        'written before fix',
      );

      // Never allow mismatched peer signatures even if clamped differs from raw.
      await expectLater(
        PrivateMessageService().decryptWithKeys(
          skewedSelfCiphertext,
          context: 'workspace/alice',
          user: 'alice',
          sender: 'bob',
          identity: rawRestored,
          senderPublicKey: publishedPublic,
          senderSigningKey: publishedSigning,
        ),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test(
    'cross-subdomain handoff seals seed cleanly and rejects wrong account AAD or corruption',
    () async {
      final pair = await cipher.newIdentity();
      final seed = await pair.extractPrivateKeyBytes();
      final wrappingKey = await (await AesGcm.with256bits().newSecretKey())
          .extractBytes();

      final envelope = await PrivateMessageService.sealHandoffSeed(
        seed: seed,
        wrappingKey: wrappingKey,
        userId: 'user-alice',
      );
      final restored = await PrivateMessageService.openHandoffSeed(
        encodedEnvelope: envelope,
        wrappingKey: wrappingKey,
        userId: 'user-alice',
      );
      expect(restored, equals(seed));

      final wrongUser = await PrivateMessageService.openHandoffSeed(
        encodedEnvelope: envelope,
        wrappingKey: wrappingKey,
        userId: 'user-bob',
      );
      expect(wrongUser, isNull);

      final malformed = await PrivateMessageService.openHandoffSeed(
        encodedEnvelope: 'not-base64!',
        wrappingKey: wrappingKey,
        userId: 'user-alice',
      );
      expect(malformed, isNull);
    },
  );

  test(
    'decrypts historical pre-rebrand envelopes and recovers self-authored signing domain drift',
    () async {
      final alice = await cipher.newIdentity();
      final bob = await cipher.newIdentity();
      final alicePublic = await alice.extractPublicKey();
      final bobPublic = await bob.extractPublicKey();
      final aliceLegacySigning = await cipher.signingPublicKey(
        alice,
        signingDomain: MessageCipher.legacySigningDomain,
      );

      // Historical message sealed with legacy pre-rebrand HKDF domains.
      final legacyCiphertext = await cipher.encrypt(
        'historical encrypted message from nov 2026',
        context: 'chat/t-legacy/m-1',
        sender: 'alice',
        identity: alice,
        recipients: {'alice': alicePublic, 'bob': bobPublic},
        signingDomain: MessageCipher.legacySigningDomain,
        e2eeDomain: MessageCipher.legacyE2eeDomain,
      );
      expect(
        await cipher.decrypt(
          legacyCiphertext,
          context: 'chat/t-legacy/m-1',
          recipient: 'bob',
          sender: 'alice',
          identity: bob,
          senderKey: alicePublic,
          signingKey: aliceLegacySigning,
        ),
        'historical encrypted message from nov 2026',
      );

      // Self-authored AI workspace written with current signingDomain while
      // account's published signing_key uses legacySigningDomain.
      final transitionWorkspaceCiphertext = await cipher.encrypt(
        '{"threads":[{"id":"t1"}]}',
        context: 'workspace/alice',
        sender: 'alice',
        identity: alice,
        recipients: {'alice': alicePublic},
        signingDomain: MessageCipher.signingDomain,
        e2eeDomain: MessageCipher.e2eeDomain,
      );
      expect(
        await PrivateMessageService().decryptWithKeys(
          transitionWorkspaceCiphertext,
          context: 'workspace/alice',
          user: 'alice',
          sender: 'alice',
          identity: alice,
          senderPublicKey: alicePublic,
          senderSigningKey: aliceLegacySigning,
        ),
        '{"threads":[{"id":"t1"}]}',
      );

      // Peer signature verification must remain strictly enforced.
      await expectLater(
        PrivateMessageService().decryptWithKeys(
          transitionWorkspaceCiphertext,
          context: 'workspace/alice',
          user: 'bob',
          sender: 'alice',
          identity: bob,
          senderPublicKey: alicePublic,
          senderSigningKey: aliceLegacySigning,
        ),
        throwsA(isA<FormatException>()),
      );
    },
  );
}
