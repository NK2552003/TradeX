import 'package:flutter_test/flutter_test.dart';
import 'package:alphajournal/features/settings/data/repositories/profile_settings_repository.dart';

void main() {
  group('Profile avatar storage path', () {
    test('places the object under the authenticated user folder', () {
      expect(
        ProfileSettingsRepositoryImpl.buildAvatarStorageObjectPath(
          userId: 'user-123',
          fileName: 'avatar.webp',
        ),
        'user-123/avatar.webp',
      );
    });

    test('rejects empty identities and nested filenames', () {
      expect(
        () => ProfileSettingsRepositoryImpl.buildAvatarStorageObjectPath(
          userId: '',
          fileName: 'avatar.webp',
        ),
        throwsArgumentError,
      );
      expect(
        () => ProfileSettingsRepositoryImpl.buildAvatarStorageObjectPath(
          userId: 'user-123',
          fileName: 'other/avatar.webp',
        ),
        throwsArgumentError,
      );
    });
  });
}
