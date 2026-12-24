import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import 'attachment_compression_service.dart';

/// In-memory image payload returned by [AppImagePicker].
///
/// Bytes are always eagerly read before returning so Web `blob:` URLs can never
/// be revoked before compression or upload begins.
@immutable
class AppPickedImage {
  const AppPickedImage({
    required this.bytes,
    required this.filename,
    required this.mimeType,
  });

  final Uint8List bytes;
  final String filename;
  final String mimeType;

  int get byteLength => bytes.length;
}

/// Cross-platform image picker that prevents Flutter Web's revoked `blob:` URL
/// errors (`Exception: Could not load Blob from its URL. Has it been revoked?`)
/// produced by `image_picker_for_web`'s `ImageResizer` (`scaled_*`) pipeline.
///
/// Strategy:
/// - **Web & Desktop gallery / multi-image:** Uses [FilePicker] first so files
///   are read straight into memory via `FileReader` (zero `blob:` URLs).
/// - **Web camera:** Omits `maxWidth`/`maxHeight`/`imageQuality` so
///   `image_picker_for_web` does not synthesize transient resized `blob:` URLs,
///   and reads bytes immediately.
/// - **Mobile (Android/iOS):** Uses [ImagePicker], reads bytes immediately in
///   one pass (never double-reading via `length()` + `readAsBytes()`), and
///   falls back cleanly to `File(path)` / [FilePicker] when needed.
class AppImagePicker {
  AppImagePicker._();

  static const int defaultMaxBytes = 15 * 1024 * 1024; // 15 MB

  static bool get _isDesktopOrWeb =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// Picks a single image and returns its eagerly-loaded bytes, normalized
  /// filename, and validated MIME type (or `null` when the user cancels).
  static Future<AppPickedImage?> pickSingleImage({
    ImageSource source = ImageSource.gallery,
    int maxBytes = defaultMaxBytes,
    double? maxDimension,
    int? imageQuality,
  }) async {
    if (source == ImageSource.gallery && _isDesktopOrWeb) {
      return _pickSingleWithFilePicker(maxBytes: maxBytes);
    }

    try {
      final ImagePicker picker = ImagePicker();
      // Never pass maxWidth/maxHeight/imageQuality on Web: `image_picker_for_web`
      // runs its canvas resizer (`scaled_*`) over temporary `blob:` URLs that
      // browsers frequently revoke before `XFile.readAsBytes()` completes.
      final XFile? picked = await picker.pickImage(
        source: source,
        maxWidth: kIsWeb ? null : maxDimension,
        maxHeight: kIsWeb ? null : maxDimension,
        imageQuality: kIsWeb ? null : (imageQuality ?? 90),
      );
      if (picked == null) return null;
      return await _materializeXFile(picked, maxBytes: maxBytes);
    } catch (error) {
      debugPrint('[AppImagePicker] ImagePicker single failed ($source): $error');
      if (source == ImageSource.gallery) {
        return _pickSingleWithFilePicker(maxBytes: maxBytes);
      }
      rethrow;
    }
  }

  /// Picks up to [limit] images and returns their eagerly-loaded bytes.
  ///
  /// Returns an empty list if the user cancels the picker.
  static Future<List<AppPickedImage>> pickMultipleImages({
    int limit = 4,
    int maxBytes = defaultMaxBytes,
    double? maxDimension,
    int? imageQuality,
  }) async {
    final int safeLimit = limit.clamp(1, 20);

    if (_isDesktopOrWeb) {
      return _pickMultipleWithFilePicker(
        limit: safeLimit,
        maxBytes: maxBytes,
      );
    }

    try {
      final ImagePicker picker = ImagePicker();
      final List<XFile> picked = safeLimit == 1
          ? <XFile>[
              if (await picker.pickImage(
                    source: ImageSource.gallery,
                    maxWidth: maxDimension,
                    maxHeight: maxDimension,
                    imageQuality: imageQuality ?? 90,
                  )
                  case final XFile single)
                single,
            ]
          : await picker.pickMultiImage(
              maxWidth: maxDimension,
              maxHeight: maxDimension,
              imageQuality: imageQuality ?? 90,
              limit: safeLimit,
            );
      if (picked.isEmpty) return const <AppPickedImage>[];

      final List<AppPickedImage> results = <AppPickedImage>[];
      for (final XFile file in picked.take(safeLimit)) {
        results.add(await _materializeXFile(file, maxBytes: maxBytes));
      }
      return results;
    } catch (error) {
      debugPrint('[AppImagePicker] ImagePicker multi failed: $error');
      return _pickMultipleWithFilePicker(
        limit: safeLimit,
        maxBytes: maxBytes,
      );
    }
  }

  /// Validates raw image bytes and constructs a normalized [AppPickedImage].
  ///
  /// Exposed for unit testing and shared by both [FilePicker] and [ImagePicker].
  static AppPickedImage normalizePickedBytes({
    required Uint8List bytes,
    required String rawFilename,
    String? declaredMime,
    String? declaredExtension,
    int maxBytes = defaultMaxBytes,
  }) {
    if (bytes.isEmpty) {
      throw const FormatException(
        'Could not read image data from the selected file. Please choose another image.',
      );
    }
    if (bytes.length > maxBytes) {
      final int mb = (maxBytes / (1024 * 1024)).ceil();
      throw FormatException('Each image must be $mb MB or smaller.');
    }

    final String? magicMime = detectImageMime(bytes);
    final String extHint = _normalizeExtension(
      declaredExtension ?? _extensionFromFilename(rawFilename),
    );
    final String? extMime = mimeFromExtension(extHint);
    final String? cleanDeclared = _normalizeImageMime(declaredMime);

    final String resolvedMime =
        magicMime ?? cleanDeclared ?? extMime ?? '';
    if (resolvedMime.isEmpty) {
      throw const FormatException(
        'Unsupported image format. Please choose a JPG, PNG, WebP, or GIF image.',
      );
    }

    final String finalExt = extensionForMime(resolvedMime);
    final String cleanName = _ensureFilenameWithExtension(
      rawFilename,
      fallbackExtension: finalExt,
    );

    return AppPickedImage(
      bytes: bytes,
      filename: cleanName,
      mimeType: resolvedMime,
    );
  }

  /// Detects common raster image formats directly from magic header bytes.
  static String? detectImageMime(Uint8List bytes) {
    final String? coreDetected = AttachmentCompressionService.detectImageMime(
      bytes,
    );
    if (coreDetected != null) return coreDetected;
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return 'image/bmp';
    }
    return null;
  }

  /// Maps a normalized file extension to its standard image MIME type.
  static String? mimeFromExtension(String? ext) {
    switch (_normalizeExtension(ext)) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'bmp':
        return 'image/bmp';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      default:
        return null;
    }
  }

  /// Maps an image MIME type back to a canonical file extension.
  static String extensionForMime(String mimeType) {
    switch (mimeType.toLowerCase().trim()) {
      case 'image/png':
        return 'png';
      case 'image/webp':
        return 'webp';
      case 'image/gif':
        return 'gif';
      case 'image/bmp':
        return 'bmp';
      case 'image/heic':
        return 'heic';
      case 'image/heif':
        return 'heif';
      case 'image/jpeg':
      case 'image/jpg':
      default:
        return 'jpg';
    }
  }

  static Future<AppPickedImage?> _pickSingleWithFilePicker({
    required int maxBytes,
  }) async {
    final PlatformFile? file = await FilePicker.pickFile(
      type: FileType.image,
    );
    if (file == null) return null;
    return _materializePlatformFile(file, maxBytes: maxBytes);
  }

  static Future<List<AppPickedImage>> _pickMultipleWithFilePicker({
    required int limit,
    required int maxBytes,
  }) async {
    if (limit <= 1) {
      final AppPickedImage? single = await _pickSingleWithFilePicker(
        maxBytes: maxBytes,
      );
      return single == null ? const <AppPickedImage>[] : <AppPickedImage>[single];
    }
    final List<PlatformFile> files = await FilePicker.pickFiles(
      type: FileType.image,
    );
    if (files.isEmpty) return const <AppPickedImage>[];
    final List<AppPickedImage> results = <AppPickedImage>[];
    for (final PlatformFile file in files.take(limit)) {
      results.add(await _materializePlatformFile(file, maxBytes: maxBytes));
    }
    return results;
  }

  static Future<AppPickedImage> _materializePlatformFile(
    PlatformFile file, {
    required int maxBytes,
  }) async {
    final int reportedSize = file.lengthSync() ?? await file.length() ?? 0;
    if (reportedSize > maxBytes) {
      final int mb = (maxBytes / (1024 * 1024)).ceil();
      throw FormatException('Each image must be $mb MB or smaller.');
    }

    Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      bytes = Uint8List(0);
    }

    if (bytes.isEmpty && !kIsWeb && file.path != null && file.path!.isNotEmpty) {
      final File diskFile = File(file.path!);
      if (await diskFile.exists()) {
        if (await diskFile.length() > maxBytes) {
          final int mb = (maxBytes / (1024 * 1024)).ceil();
          throw FormatException('Each image must be $mb MB or smaller.');
        }
        bytes = await diskFile.readAsBytes();
      }
    }

    return normalizePickedBytes(
      bytes: bytes,
      rawFilename: file.name,
      declaredExtension: file.extension,
      maxBytes: maxBytes,
    );
  }

  static Future<AppPickedImage> _materializeXFile(
    XFile file, {
    required int maxBytes,
  }) async {
    Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (error) {
      if (!kIsWeb && file.path.isNotEmpty) {
        final File diskFile = File(file.path);
        if (await diskFile.exists()) {
          bytes = await diskFile.readAsBytes();
        } else {
          throw FormatException(_friendlyReadError(error));
        }
      } else {
        throw FormatException(_friendlyReadError(error));
      }
    }

    return normalizePickedBytes(
      bytes: bytes,
      rawFilename: file.name.isNotEmpty ? file.name : 'image.jpg',
      declaredMime: file.mimeType,
      maxBytes: maxBytes,
    );
  }

  static String _friendlyReadError(Object error) {
    final String lower = error.toString().toLowerCase();
    if (lower.contains('blob') || lower.contains('revoked')) {
      return 'The browser could not read the selected image. Please pick the file again.';
    }
    return 'Could not read the selected image file. Please try another photo.';
  }

  static String? _normalizeImageMime(String? mime) {
    if (mime == null) return null;
    final String clean = mime.toLowerCase().trim();
    if (!clean.startsWith('image/') || clean.contains('svg')) return null;
    if (clean == 'image/jpg') return 'image/jpeg';
    return clean;
  }

  static String _normalizeExtension(String? raw) {
    if (raw == null) return '';
    return raw.toLowerCase().trim().replaceFirst(RegExp(r'^\.+'), '');
  }

  static String _extensionFromFilename(String name) {
    final int dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1);
  }

  static String _ensureFilenameWithExtension(
    String rawName, {
    required String fallbackExtension,
  }) {
    final String trimmed = rawName.trim().replaceAll(RegExp(r'[/\\]'), '_');
    // Strip the synthetic `scaled_` prefix added by image_picker if present.
    final String cleaned = trimmed.startsWith('scaled_')
        ? trimmed.substring('scaled_'.length)
        : trimmed;
    if (cleaned.isEmpty) return 'image.$fallbackExtension';
    final int dot = cleaned.lastIndexOf('.');
    if (dot <= 0 || dot == cleaned.length - 1) {
      return '$cleaned.$fallbackExtension';
    }
    final String existingExt = _normalizeExtension(cleaned.substring(dot + 1));
    if (mimeFromExtension(existingExt) != null) {
      return cleaned;
    }
    return '${cleaned.substring(0, dot)}.$fallbackExtension';
  }
}
