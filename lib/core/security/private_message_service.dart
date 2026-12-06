import 'dart:async';
import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint, kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/config/cross_subdomain_storage.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'message_cipher.dart';

class PrivateMessageService {
  static final instance = PrivateMessageService();
  static const String _handoffDataCookie = 'ax_e2ee_v1';
  static const String _handoffKeyCookie = 'ax_e2ee_k';

  final cipher = MessageCipher();
  final storage = const FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  final ValueNotifier<int> unlockRevision = ValueNotifier<int>(0);

  String? _cachedUserId;
  List<int>? _cachedSeed;
  bool _verifiedForCurrentUser = false;
  DateTime? _statusVerifiedAt;
  Future<({bool unlocked, bool hasIdentity})>? _inFlightStatusCheck;
  static const Duration _statusCacheTtl = Duration(minutes: 5);
  static const Duration _participantsCacheTtl = Duration(minutes: 2);
  final Map<String, ({SimplePublicKey publicKey, SimplePublicKey signingKey})>
  _peerKeyCache =
      <String, ({SimplePublicKey publicKey, SimplePublicKey signingKey})>{};
  final Map<
    String,
    Future<({SimplePublicKey publicKey, SimplePublicKey signingKey})>
  >
  _peerKeyInFlight =
      <
        String,
        Future<({SimplePublicKey publicKey, SimplePublicKey signingKey})>
      >{};
  final Map<String, ({List<String> users, DateTime expiresAt})>
  _participantsCache = <String, ({List<String> users, DateTime expiresAt})>{};

  SupabaseClient get client => SupabaseConfig.client!;
  String get owner =>
      client.auth.currentUser?.id ?? (throw StateError('Sign in required.'));
  String _key(String user) =>
      'alphajournal.e2ee.${SupabaseConfig.supabaseUrl}.$user';
  String _legacyKey(String user) =>
      'tradex.e2ee.${SupabaseConfig.supabaseUrl}.$user';

  Future<String?> _readStoredSeed(String user) async {
    final current = await storage.read(key: _key(user));
    if (current != null && current.isNotEmpty) return current;
    final legacy = await storage.read(key: _legacyKey(user));
    if (legacy == null || legacy.isEmpty) return null;
    await storage.write(key: _key(user), value: legacy);
    await storage.delete(key: _legacyKey(user));
    return legacy;
  }

  /// Returns `true` immediately only when the active user's 32-byte E2EE seed
  /// is loaded in memory AND verified against `message_identities.public_key`.
  bool get isLocallyUnlockedFast {
    if (!SupabaseConfig.isConfigured) return false;
    final userId = SupabaseConfig.client?.auth.currentUser?.id;
    return _verifiedForCurrentUser &&
        userId != null &&
        userId == _cachedUserId &&
        _cachedSeed != null &&
        _cachedSeed!.length == 32;
  }

  /// Resolves the `(identity, signingDomain)` combination whose derived
  /// Ed25519 public key matches [expectedSigning], checking both current and
  /// pre-rebrand compatibility domains and raw/clamped WebCrypto seed variants.
  Future<({SimpleKeyPair identity, String signingDomain})?>
  _resolveMatchingSigningConfig(List<int> seed, String expectedSigning) async {
    if (seed.length != 32 || expectedSigning.isEmpty) return null;
    final rawIdentity = await cipher.identityFromSeedBytes(seed);
    final clampedIdentity = await X25519().newKeyPairFromSeed(seed);
    final candidates = <({SimpleKeyPair identity, String signingDomain})>[
      (identity: rawIdentity, signingDomain: MessageCipher.signingDomain),
      (identity: clampedIdentity, signingDomain: MessageCipher.signingDomain),
      // Compatibility readers for immutable pre-rebrand signing keys.
      (
        identity: rawIdentity,
        signingDomain: MessageCipher.legacySigningDomain,
      ),
      (
        identity: clampedIdentity,
        signingDomain: MessageCipher.legacySigningDomain,
      ),
    ];
    for (final candidate in candidates) {
      final derived = await cipher.signingPublicKey(
        candidate.identity,
        signingDomain: candidate.signingDomain,
      );
      if (base64Encode(derived.bytes) == expectedSigning) {
        return candidate;
      }
    }
    return null;
  }

  Future<bool> _matchesIdentityRow(
    List<int> seed,
    Map<String, dynamic> row,
  ) async {
    if (seed.length != 32) return false;
    final expectedPublic = row['public_key']?.toString() ?? '';
    final expectedSigning = row['signing_key']?.toString() ?? '';
    if (expectedPublic.isEmpty) return false;

    final identity = await cipher.identityFromSeedBytes(seed);
    final public = await identity.extractPublicKey();
    if (base64Encode(public.bytes) != expectedPublic) {
      return false;
    }
    if (expectedSigning.isNotEmpty) {
      final resolved = await _resolveMatchingSigningConfig(
        seed,
        expectedSigning,
      );
      if (resolved == null) {
        return false;
      }
    }
    return true;
  }

  /// Seals a 32-byte seed into a compact base64 AES-256-GCM envelope bound to
  /// [userId] via AAD for cross-subdomain session handoff on `.alphajournal.in`.
  static Future<String> sealHandoffSeed({
    required List<int> seed,
    required List<int> wrappingKey,
    required String userId,
  }) async {
    final algorithm = AesGcm.with256bits();
    final box = await algorithm.encrypt(
      seed,
      secretKey: SecretKey(wrappingKey),
      aad: utf8.encode('handoff/$userId'),
    );
    return base64Encode(<int>[
      ...box.nonce,
      ...box.cipherText,
      ...box.mac.bytes,
    ]);
  }

  /// Unseals a cross-subdomain handoff envelope created by [sealHandoffSeed].
  static Future<List<int>?> openHandoffSeed({
    required String encodedEnvelope,
    required List<int> wrappingKey,
    required String userId,
  }) async {
    try {
      final raw = base64Decode(encodedEnvelope);
      // 12-byte nonce + 32-byte seed + 16-byte GCM tag = 60 bytes.
      if (raw.length != 60 || wrappingKey.length != 32) return null;
      final algorithm = AesGcm.with256bits();
      final clear = await algorithm.decrypt(
        SecretBox(
          raw.sublist(12, 44),
          nonce: raw.sublist(0, 12),
          mac: Mac(raw.sublist(44, 60)),
        ),
        secretKey: SecretKey(wrappingKey),
        aad: utf8.encode('handoff/$userId'),
      );
      return clear.length == 32 ? clear : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _persistUnlockedSeed(String user, List<int> seed) async {
    _cachedUserId = user;
    _cachedSeed = List<int>.unmodifiable(seed);
    _verifiedForCurrentUser = true;
    if (kIsWeb) {
      // Never persist E2EE private key seeds or wrapping keys in JS-readable
      // cookies or localStorage on web: keep the unlocked seed strictly in
      // memory and proactively scrub any legacy handoff cookies.
      CrossSubdomainState.removeFlag(_handoffDataCookie);
      CrossSubdomainState.removeFlag(_handoffKeyCookie);
    } else {
      await storage.write(key: _key(user), value: base64Encode(seed));
    }
    unlockRevision.value++;
  }

  /// Attempts to populate candidate seed bytes in memory from platform
  /// [FlutterSecureStorage] (native Keychain/Keystore). On web, E2EE private
  /// seeds remain strictly in-memory and any legacy `.alphajournal.in` handoff
  /// cookies are immediately scrubbed so private keys never travel in HTTP
  /// headers or remain exposed to `document.cookie`.
  ///
  /// Does NOT mark the session as unlocked or increment [unlockRevision] until
  /// [checkStatus] verifies the seed against `message_identities.public_key`.
  Future<bool> warmFromCache() async {
    if (!SupabaseConfig.isConfigured) return false;
    final user = SupabaseConfig.client?.auth.currentUser?.id;
    if (user == null) {
      _cachedUserId = null;
      _cachedSeed = null;
      _verifiedForCurrentUser = false;
      return false;
    }
    if (kIsWeb) {
      CrossSubdomainState.removeFlag(_handoffDataCookie);
      CrossSubdomainState.removeFlag(_handoffKeyCookie);
    }
    if (_cachedUserId == user &&
        _cachedSeed != null &&
        _cachedSeed!.length == 32) {
      return true;
    }
    _cachedUserId = null;
    _cachedSeed = null;
    _verifiedForCurrentUser = false;
    if (kIsWeb) {
      // Scrub any legacy browser-persisted seed so web E2EE stays memory-only.
      try {
        await storage.delete(key: _key(user));
        await storage.delete(key: _legacyKey(user));
      } catch (_) {}
      return false;
    }
    try {
      final stored = await _readStoredSeed(user);
      if (stored != null && stored.isNotEmpty) {
        final decoded = base64Decode(stored);
        if (decoded.length == 32) {
          _cachedUserId = user;
          _cachedSeed = List<int>.unmodifiable(decoded);
          return true;
        }
      }
    } catch (_) {
      await storage.delete(key: _key(user));
      await storage.delete(key: _legacyKey(user));
    }
    return false;
  }

  /// Invalidates cached E2EE participant IDs for [threadId] immediately after
  /// group membership changes so removed members stop receiving new ciphertexts.
  void invalidateThreadParticipants(String threadId) {
    final clean = threadId.trim();
    if (clean.isEmpty) return;
    _participantsCache.removeWhere(
      (String key, _) => key == clean || key.endsWith(':$clean'),
    );
  }

  /// Clears in-memory and shared cross-subdomain E2EE unlock state on logout.
  static Future<void> clearLocalUnlockCache({String? userId}) async {
    final targetUser =
        (userId != null && userId.isNotEmpty ? userId : null) ??
        instance._cachedUserId ??
        (SupabaseConfig.isConfigured
            ? SupabaseConfig.client?.auth.currentUser?.id
            : null);
    instance._cachedUserId = null;
    instance._cachedSeed = null;
    instance._verifiedForCurrentUser = false;
    instance._statusVerifiedAt = null;
    instance._inFlightStatusCheck = null;
    instance._peerKeyCache.clear();
    instance._peerKeyInFlight.clear();
    instance._participantsCache.clear();
    CrossSubdomainState.removeFlag(_handoffDataCookie);
    CrossSubdomainState.removeFlag(_handoffKeyCookie);
    if (targetUser != null && targetUser.isNotEmpty) {
      try {
        final String baseKey = instance._key(targetUser);
        await instance.storage.delete(key: baseKey);
        await instance.storage.delete(key: instance._legacyKey(targetUser));
        final allKeys = await instance.storage.readAll();
        final String peerPrefix = '$baseKey.peer.';
        for (final k in allKeys.keys) {
          if (k.startsWith(peerPrefix)) {
            await instance.storage.delete(key: k);
          }
        }
      } catch (_) {}
    }
    instance.unlockRevision.value++;
  }

  Future<SimpleKeyPair> _identity(String user) async {
    if (_cachedUserId == user &&
        _cachedSeed != null &&
        _cachedSeed!.length == 32) {
      return cipher.identityFromSeedBytes(_cachedSeed!);
    }
    await warmFromCache();
    if (_cachedUserId == user &&
        _cachedSeed != null &&
        _cachedSeed!.length == 32) {
      return cipher.identityFromSeedBytes(_cachedSeed!);
    }
    final encoded = await _readStoredSeed(user);
    if (encoded == null) {
      throw StateError(
        'Unlock encrypted messaging with your account password or recovery passphrase.',
      );
    }
    final decoded = base64Decode(encoded);
    _cachedUserId = user;
    _cachedSeed = List<int>.unmodifiable(decoded);
    return cipher.identityFromSeedBytes(decoded);
  }

  Future<SimpleKeyPair> _verifiedIdentity(String user) async {
    if (_verifiedForCurrentUser &&
        _cachedUserId == user &&
        _cachedSeed != null &&
        _cachedSeed!.length == 32) {
      return cipher.identityFromSeedBytes(_cachedSeed!);
    }
    final status = await checkStatus();
    if (!status.unlocked ||
        !_verifiedForCurrentUser ||
        _cachedUserId != user ||
        _cachedSeed == null ||
        _cachedSeed!.length != 32) {
      throw StateError(
        'Unlock encrypted messaging with your account password or recovery passphrase.',
      );
    }
    return cipher.identityFromSeedBytes(_cachedSeed!);
  }

  /// Checks identity existence and local key unlock state in a single query.
  Future<({bool unlocked, bool hasIdentity})> checkStatus({
    bool forceRefresh = false,
  }) async {
    final user = owner;
    if (!forceRefresh &&
        _verifiedForCurrentUser &&
        _cachedUserId == user &&
        _cachedSeed != null &&
        _cachedSeed!.length == 32 &&
        _statusVerifiedAt != null &&
        DateTime.now().difference(_statusVerifiedAt!) < _statusCacheTtl) {
      return (unlocked: true, hasIdentity: true);
    }
    if (!forceRefresh && _inFlightStatusCheck != null) {
      return _inFlightStatusCheck!;
    }
    final future = _checkStatusImpl(user);
    _inFlightStatusCheck = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightStatusCheck, future)) {
        _inFlightStatusCheck = null;
      }
    }
  }

  Future<({bool unlocked, bool hasIdentity})> _checkStatusImpl(
    String user,
  ) async {
    final bool wasVerified =
        _verifiedForCurrentUser && _cachedUserId == user && _cachedSeed != null;
    final warmed = await warmFromCache();
    final row = await client
        .from('message_identities')
        .select('public_key,signing_key')
        .eq('user_id', user)
        .maybeSingle();
    if (row == null) {
      _cachedUserId = null;
      _cachedSeed = null;
      _verifiedForCurrentUser = false;
      _statusVerifiedAt = null;
      await storage.delete(key: _key(user));
      await storage.delete(key: _legacyKey(user));
      CrossSubdomainState.removeFlag(_handoffDataCookie);
      CrossSubdomainState.removeFlag(_handoffKeyCookie);
      if (wasVerified) unlockRevision.value++;
      return (unlocked: false, hasIdentity: false);
    }
    if (!warmed) {
      final stored = await _readStoredSeed(user);
      if (stored == null) {
        _verifiedForCurrentUser = false;
        _statusVerifiedAt = null;
        if (wasVerified) unlockRevision.value++;
        return (unlocked: false, hasIdentity: true);
      }
    }
    try {
      final identity = await _identity(user);
      final seedBytes = await identity.extractPrivateKeyBytes();
      final matches = await _matchesIdentityRow(
        seedBytes,
        Map<String, dynamic>.from(row),
      );
      if (!matches) {
        // Clear mismatched local cache so the user can re-unlock cleanly.
        _cachedUserId = null;
        _cachedSeed = null;
        _verifiedForCurrentUser = false;
        _statusVerifiedAt = null;
        await storage.delete(key: _key(user));
        await storage.delete(key: _legacyKey(user));
        CrossSubdomainState.removeFlag(_handoffDataCookie);
        CrossSubdomainState.removeFlag(_handoffKeyCookie);
        if (wasVerified) unlockRevision.value++;
        return (unlocked: false, hasIdentity: true);
      }
      _cachedUserId = user;
      _cachedSeed = List<int>.unmodifiable(seedBytes);
      _verifiedForCurrentUser = true;
      _statusVerifiedAt = DateTime.now();
      if (kIsWeb &&
          CrossSubdomainState.getFlag(_handoffDataCookie) == null &&
          _cachedSeed != null) {
        await _persistUnlockedSeed(user, _cachedSeed!);
      } else if (!wasVerified) {
        unlockRevision.value++;
      }
      return (unlocked: true, hasIdentity: true);
    } on FormatException {
      _cachedUserId = null;
      _cachedSeed = null;
      _verifiedForCurrentUser = false;
      _statusVerifiedAt = null;
      await storage.delete(key: _key(user));
      await storage.delete(key: _legacyKey(user));
      CrossSubdomainState.removeFlag(_handoffDataCookie);
      CrossSubdomainState.removeFlag(_handoffKeyCookie);
      if (wasVerified) unlockRevision.value++;
      return (unlocked: false, hasIdentity: true);
    }
  }

  Future<bool> hasIdentity() async => (await checkStatus()).hasIdentity;

  Future<bool> isUnlocked() async => (await checkStatus()).unlocked;

  Future<void> unlock(
    String passphrase, {
    bool allowAccountPassword = false,
  }) async {
    final user = owner;
    if (passphrase.isEmpty) {
      throw StateError(
        'Enter your account password or recovery passphrase to unlock.',
      );
    }
    final row = await client
        .from('message_identities')
        .select('public_key,signing_key,salt,backup')
        .eq('user_id', user)
        .maybeSingle();
    if (row == null && !allowAccountPassword && passphrase.trim().length < 16) {
      throw StateError(
        'Choose a recovery passphrase of at least 16 characters. Save it in your password manager.',
      );
    }
    if (row == null && allowAccountPassword && passphrase.isEmpty) {
      throw StateError(
        'Enter your account password to secure encrypted messaging.',
      );
    }
    final salt = row == null
        ? (await AesGcm.with256bits().newSecretKey()).extractBytes()
        : Future.value(base64Decode(row['salt'] as String));
    final saltBytes = await salt;
    final recoveryKey =
        await Pbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: 600000,
          bits: 256,
        ).deriveKey(
          secretKey: SecretKey(utf8.encode(passphrase)),
          nonce: saltBytes,
        );
    List<int> seed;
    if (row == null) {
      final existingPublic = await client
          .from('message_public_keys')
          .select('user_id')
          .eq('user_id', user)
          .maybeSingle();
      if (existingPublic != null) {
        _cachedUserId = null;
        _cachedSeed = null;
        _verifiedForCurrentUser = false;
        throw StateError(
          'Your encryption identity could not be read. Refresh status or contact support.',
        );
      }
      final pair = await cipher.newIdentity();
      seed = await pair.extractPrivateKeyBytes();
      final public = await pair.extractPublicKey();
      final backup = await cipher.seal(seed, recoveryKey, 'recovery/$user');
      await client.from('message_identities').insert({
        'user_id': user,
        'public_key': base64Encode(public.bytes),
        'signing_key': base64Encode(
          (await cipher.signingPublicKey(pair)).bytes,
        ),
        'salt': base64Encode(saltBytes),
        'backup': backup,
      });
    } else {
      try {
        seed = await cipher.open(
          Map<String, dynamic>.from(row['backup'] as Map),
          recoveryKey,
          'recovery/$user',
        );
        final matches = await _matchesIdentityRow(
          seed,
          Map<String, dynamic>.from(row),
        );
        if (!matches) {
          throw const FormatException('Identity mismatch');
        }
      } catch (_) {
        // Never retain or trust any stale cached key after a wrong passphrase.
        _cachedUserId = null;
        _cachedSeed = null;
        _verifiedForCurrentUser = false;
        throw StateError(
          'Incorrect password or recovery passphrase. Please check and try again.',
        );
      }
    }
    if (owner != user) throw StateError('Account changed. Please try again.');
    _statusVerifiedAt = DateTime.now();
    await _persistUnlockedSeed(user, seed);
  }

  /// Automatically initializes or unlocks E2EE keys using the password just
  /// entered during login/signup. Returns `false` silently when a legacy
  /// account uses a separate recovery passphrase so auth itself is never
  /// interrupted.
  Future<bool> trySilentUnlockWithPassword(String password) async {
    if (!SupabaseConfig.isConfigured || password.isEmpty) return false;
    final user = SupabaseConfig.client?.auth.currentUser?.id;
    if (user == null) return false;
    try {
      final status = await checkStatus();
      if (status.unlocked) return true;
      await unlock(password, allowAccountPassword: true);
      return true;
    } catch (e) {
      debugPrint('[PrivateMessageService] Silent password unlock skipped: $e');
      return false;
    }
  }

  /// Re-wraps the already-unlocked E2EE seed with [newSecret] without changing
  /// immutable `public_key` or `signing_key`. Call after changing account
  /// password so future logins continue unlocking automatically.
  Future<void> rekeyBackup(String newSecret) async {
    if (newSecret.isEmpty) {
      throw StateError(
        'A valid password is required to re-wrap encryption keys.',
      );
    }
    final user = owner;
    final identity = await _verifiedIdentity(user);
    final seed = await identity.extractPrivateKeyBytes();
    final saltBytes = await (await AesGcm.with256bits().newSecretKey())
        .extractBytes();
    final newKey = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 600000,
      bits: 256,
    ).deriveKey(secretKey: SecretKey(utf8.encode(newSecret)), nonce: saltBytes);
    final backup = await cipher.seal(seed, newKey, 'recovery/$user');
    await client
        .from('message_identities')
        .update({'salt': base64Encode(saltBytes), 'backup': backup})
        .eq('user_id', user);
    _statusVerifiedAt = DateTime.now();
    await _persistUnlockedSeed(user, seed);
  }

  /// Updates the E2EE recovery passphrase without changing the account's
  /// published X25519/Ed25519 keys, preserving all existing encrypted messages
  /// and AI workspace history.
  ///
  /// When the device is not yet unlocked, [currentPassphrase] is verified first
  /// via [unlock] before re-wrapping the seed under [newPassphrase].
  Future<void> updatePassphrase({
    String? currentPassphrase,
    required String newPassphrase,
    bool allowAccountPassword = false,
  }) async {
    if (newPassphrase.isEmpty) {
      throw StateError('Enter a new recovery passphrase.');
    }
    if (!allowAccountPassword && newPassphrase.trim().length < 16) {
      throw StateError(
        'Choose a recovery passphrase of at least 16 characters. Save it in your password manager.',
      );
    }
    final status = await checkStatus();
    if (!status.hasIdentity) {
      await unlock(newPassphrase, allowAccountPassword: allowAccountPassword);
      return;
    }
    if (!status.unlocked) {
      final current = currentPassphrase ?? '';
      if (current.isEmpty) {
        throw StateError(
          'Enter your current password or recovery passphrase to verify ownership before changing your passkey.',
        );
      }
      await unlock(current, allowAccountPassword: true);
    }
    await rekeyBackup(newPassphrase);
  }

  /// Generates a fresh E2EE identity and replaces the signed-in owner's
  /// `message_identities` / `message_public_keys` via the server-verified
  /// `reset_own_message_identity` RPC.
  ///
  /// Use this only when the user forgot their previous recovery passphrase and
  /// explicitly confirmed that older encrypted messages and AI history locked
  /// to the lost key cannot be recovered.
  Future<void> resetIdentity(
    String newPassphrase, {
    bool allowAccountPassword = false,
  }) async {
    final user = owner;
    if (newPassphrase.isEmpty) {
      throw StateError('Enter a new recovery passphrase to reset encryption.');
    }
    if (!allowAccountPassword && newPassphrase.trim().length < 16) {
      throw StateError(
        'Choose a recovery passphrase of at least 16 characters. Save it in your password manager.',
      );
    }

    final pair = await cipher.newIdentity();
    final seed = await pair.extractPrivateKeyBytes();
    final public = await pair.extractPublicKey();
    final signing = await cipher.signingPublicKey(pair);
    final publicKeyB64 = base64Encode(public.bytes);
    final signingKeyB64 = base64Encode(signing.bytes);
    final saltBytes = await (await AesGcm.with256bits().newSecretKey())
        .extractBytes();
    final recoveryKey = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 600000,
      bits: 256,
    ).deriveKey(
      secretKey: SecretKey(utf8.encode(newPassphrase)),
      nonce: saltBytes,
    );
    final backup = await cipher.seal(seed, recoveryKey, 'recovery/$user');

    try {
      await client.rpc(
        'reset_own_message_identity',
        params: <String, dynamic>{
          'p_public_key': publicKeyB64,
          'p_signing_key': signingKeyB64,
          'p_salt': base64Encode(saltBytes),
          'p_backup': backup,
        },
      );
    } on PostgrestException catch (error) {
      final msg = error.message.toLowerCase();
      if (error.code == 'PGRST202' ||
          error.code == '42883' ||
          msg.contains('could not find the function')) {
        throw StateError(
          'Passkey reset is not enabled on the server yet. Apply the latest Supabase security migration and retry.',
        );
      }
      rethrow;
    }

    if (owner != user) throw StateError('Account changed. Please try again.');

    // Refresh local self-key pin and clear cached peer/status maps so all
    // subsequent encrypt/decrypt operations immediately use the rotated key.
    _peerKeyCache.remove('$user:$user');
    _peerKeyInFlight.remove('$user:$user');
    _inFlightStatusCheck = null;
    try {
      await storage.write(
        key: '${_key(user)}.peer.$user',
        value: '$publicKeyB64:$signingKeyB64',
      );
    } catch (_) {}

    _statusVerifiedAt = DateTime.now();
    await _persistUnlockedSeed(user, seed);
  }

  /// Batch-fetches and caches immutable peer public keys in a single query to
  /// eliminate N+1 `message_public_keys` round-trips across message threads.
  Future<void> preloadPeerKeys(Iterable<String> users) async {
    if (!SupabaseConfig.isConfigured) return;
    final String currentOwner;
    try {
      currentOwner = owner;
    } catch (_) {
      return;
    }
    final missing = <String>[];
    for (final raw in users) {
      final user = raw.trim();
      if (user.isEmpty) continue;
      final cacheKey = '$currentOwner:$user';
      if (!_peerKeyCache.containsKey(cacheKey) &&
          !_peerKeyInFlight.containsKey(cacheKey) &&
          !missing.contains(user)) {
        missing.add(user);
      }
    }
    if (missing.isEmpty) return;

    try {
      final rows = await client
          .from('message_public_keys')
          .select('user_id,public_key,signing_key')
          .inFilter('user_id', missing);
      for (final raw in (rows as List<dynamic>).whereType<Map>()) {
        final row = Map<String, dynamic>.from(raw);
        final userId = row['user_id']?.toString() ?? '';
        final pubRaw = row['public_key']?.toString() ?? '';
        final sigRaw = row['signing_key']?.toString() ?? '';
        if (userId.isEmpty || pubRaw.isEmpty || sigRaw.isEmpty) continue;
        final resolved = await _verifyAndPinPeerRow(
          currentOwner: currentOwner,
          user: userId,
          pubRaw: pubRaw,
          sigRaw: sigRaw,
        );
        _peerKeyCache['$currentOwner:$userId'] = resolved;
      }
    } catch (_) {
      // Leave uncached so individual _peerKeys calls can surface exact errors.
    }
  }

  Future<({SimplePublicKey publicKey, SimplePublicKey signingKey})>
  _verifyAndPinPeerRow({
    required String currentOwner,
    required String user,
    required String pubRaw,
    required String sigRaw,
  }) async {
    final key = '$pubRaw:$sigRaw';
    final pinName = '${_key(currentOwner)}.peer.$user';
    String? pinned;
    try {
      pinned = await storage.read(key: pinName);
    } catch (_) {
      pinned = null;
    }
    if (pinned != null && pinned != key) {
      throw StateError('Recipient encryption key changed. Sending is blocked.');
    }
    if (pinned == null) {
      try {
        await storage.write(key: pinName, value: key);
      } catch (_) {}
    }
    return (
      publicKey: SimplePublicKey(
        base64Decode(pubRaw),
        type: KeyPairType.x25519,
      ),
      signingKey: SimplePublicKey(
        base64Decode(sigRaw),
        type: KeyPairType.ed25519,
      ),
    );
  }

  Future<({SimplePublicKey publicKey, SimplePublicKey signingKey})> _peerKeys(
    String user,
  ) async {
    final currentOwner = owner;
    final cacheKey = '$currentOwner:$user';
    final cached = _peerKeyCache[cacheKey];
    if (cached != null) return cached;

    final inFlight = _peerKeyInFlight[cacheKey];
    if (inFlight != null) return inFlight;

    final future = () async {
      final row = await client
          .from('message_public_keys')
          .select('public_key,signing_key')
          .eq('user_id', user)
          .maybeSingle();
      if (row == null) {
        throw StateError(
          'A recipient must set up encrypted messaging before you can send.',
        );
      }
      final resolved = await _verifyAndPinPeerRow(
        currentOwner: currentOwner,
        user: user,
        pubRaw: row['public_key'] as String,
        sigRaw: row['signing_key'] as String,
      );
      _peerKeyCache[cacheKey] = resolved;
      return resolved;
    }();

    _peerKeyInFlight[cacheKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_peerKeyInFlight[cacheKey], future)) {
        _peerKeyInFlight.remove(cacheKey);
      }
    }
  }

  Future<SimplePublicKey> publicKey(String user) async =>
      (await _peerKeys(user)).publicKey;

  Future<SimplePublicKey> signingPublicKey(String user) async =>
      (await _peerKeys(user)).signingKey;

  Future<String> encrypt(
    String value,
    String context,
    Iterable<String> users,
  ) async {
    final user = owner;
    final targetIds = <String>{...users, user};
    await preloadPeerKeys(targetIds);
    final recipients = <String, SimplePublicKey>{};
    for (final id in targetIds) {
      recipients[id] = await publicKey(id);
    }
    var identity = await _verifiedIdentity(user);
    final localPublic = await identity.extractPublicKey();
    if (!_bytesEqual(localPublic.bytes, recipients[user]!.bytes)) {
      await clearLocalUnlockCache(userId: user);
      throw StateError(
        'Unlock encrypted messaging with your account password or recovery passphrase.',
      );
    }
    // Ensure the signing key derived from identity matches the published
    // signing_key (handles legacy unclamped/clamped seeds and pre-rebrand
    // immutable signing domains).
    final publishedSigning = await signingPublicKey(user);
    final seedBytes = await identity.extractPrivateKeyBytes();
    final matchedSigning = await _resolveMatchingSigningConfig(
      seedBytes,
      base64Encode(publishedSigning.bytes),
    );
    var signingDomain = MessageCipher.signingDomain;
    if (matchedSigning != null) {
      identity = matchedSigning.identity;
      signingDomain = matchedSigning.signingDomain;
    }
    if (owner != user) throw StateError('Account changed. Please try again.');
    return cipher.encrypt(
      value,
      context: context,
      sender: user,
      identity: identity,
      recipients: recipients,
      signingDomain: signingDomain,
    );
  }

  Future<String> decrypt(String value, String context, String sender) async {
    // Historic plaintext remains readable; only new writes are encrypted.
    if (!value.startsWith(MessageCipher.prefix)) return value;
    final user = owner;
    final identity = await _verifiedIdentity(user);
    final peer = await _peerKeys(sender);
    final senderPublicKey = peer.publicKey;
    final senderSigningKey = peer.signingKey;
    try {
      final plain = await decryptWithKeys(
        value,
        context: context,
        user: user,
        sender: sender,
        identity: identity,
        senderPublicKey: senderPublicKey,
        senderSigningKey: senderSigningKey,
      );
      if (owner != user) throw StateError('Account changed. Please try again.');
      return plain;
    } on SecretBoxAuthenticationError {
      if (sender == user) {
        final localPublic = await identity.extractPublicKey();
        if (!_bytesEqual(localPublic.bytes, senderPublicKey.bytes)) {
          await clearLocalUnlockCache(userId: user);
          throw StateError(
            'Unlock encrypted messaging with your account password or recovery passphrase.',
          );
        }
      }
      rethrow;
    }
  }

  /// Opens an encrypted payload using already-resolved keys, with single-user
  /// recovery for self-encrypted rows signed during WebCrypto clamping skew.
  Future<String> decryptWithKeys(
    String value, {
    required String context,
    required String user,
    required String sender,
    required SimpleKeyPair identity,
    required SimplePublicKey senderPublicKey,
    required SimplePublicKey senderSigningKey,
  }) async {
    try {
      return await cipher.decrypt(
        value,
        context: context,
        recipient: user,
        sender: sender,
        identity: identity,
        senderKey: senderPublicKey,
        signingKey: senderSigningKey,
      );
    } on FormatException catch (error) {
      if (sender != user ||
          !error.message.contains('Message signature is invalid')) {
        rethrow;
      }
      // Recover self-encrypted rows written while _identity used raw/clamped
      // WebCrypto seed bytes or pre/post-rebrand Ed25519 signing domains.
      final seedBytes = await identity.extractPrivateKeyBytes();
      final clamped = await X25519().newKeyPairFromSeed(seedBytes);
      final candidates = <SimplePublicKey>[
        await cipher.signingPublicKey(
          identity,
          signingDomain: MessageCipher.signingDomain,
        ),
        await cipher.signingPublicKey(
          clamped,
          signingDomain: MessageCipher.signingDomain,
        ),
        await cipher.signingPublicKey(
          identity,
          signingDomain: MessageCipher.legacySigningDomain,
        ),
        await cipher.signingPublicKey(
          clamped,
          signingDomain: MessageCipher.legacySigningDomain,
        ),
      ];
      for (final candidate in candidates) {
        if (_bytesEqual(candidate.bytes, senderSigningKey.bytes)) continue;
        try {
          return await cipher.decrypt(
            value,
            context: context,
            recipient: user,
            sender: sender,
            identity: identity,
            senderKey: senderPublicKey,
            signingKey: candidate,
          );
        } on FormatException {
          continue;
        }
      }
      rethrow;
    }
  }

  bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  Future<List<String>> participants(
    String thread, {
    bool forceRefresh = false,
  }) async {
    final currentOwner = owner;
    final cacheKey = '$currentOwner:$thread';
    final cached = _participantsCache[cacheKey];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().isBefore(cached.expiresAt)) {
      return cached.users;
    }
    final rows = await client
        .from('chat_participants')
        .select('user_id')
        .eq('thread_id', thread)
        .limit(100);
    final users = rows.map((r) => r['user_id'] as String).toList();
    if (!users.contains(currentOwner) || users.length < 2) {
      throw StateError('Conversation membership is incomplete.');
    }
    _participantsCache[cacheKey] = (
      users: List<String>.unmodifiable(users),
      expiresAt: DateTime.now().add(_participantsCacheTtl),
    );
    return users;
  }

  Future<String> encryptChat(String value, String thread, String id) async =>
      encrypt(value, 'chat/$thread/$id', await participants(thread));
}
