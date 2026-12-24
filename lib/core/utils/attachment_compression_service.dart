import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'attachment_audio_codec_stub.dart'
    if (dart.library.js_interop) 'attachment_audio_codec_web.dart'
    as browser_audio_codec;
import 'attachment_image_codec_stub.dart'
    if (dart.library.js_interop) 'attachment_image_codec_web.dart'
    as browser_codec;

/// Representation of an optimized attachment ready for cloud storage upload.
class CompressedAttachment {
  const CompressedAttachment({
    required this.bytes,
    required this.filename,
    required this.mimeType,
    required this.isImage,
    this.isAudio = false,
    this.durationSeconds,
    this.coverArtBytes,
    this.coverArtMimeType,
    this.detectedTitle,
    this.detectedArtist,
    required this.originalByteSize,
    required this.compressedByteSize,
  });

  /// The binary payload (compressed into modern WebP for images or optimized
  /// mono/metadata-stripped audio for audio attachments).
  final Uint8List bytes;

  /// The updated filename with optimal extension (e.g. `.webp` for compressed images).
  final String filename;

  /// The standard MIME type (e.g. `image/webp`, `audio/mpeg`, `audio/wav`).
  final String mimeType;

  /// Whether the attachment is an image.
  final bool isImage;

  /// Whether the attachment is an audio clip.
  final bool isAudio;

  /// Optional detected audio clip duration in whole seconds.
  final int? durationSeconds;

  /// Optional compressed album cover artwork extracted from embedded audio tags
  /// (ID3v2 APIC/PIC, MP4/M4A covr, FLAC PICTURE).
  final Uint8List? coverArtBytes;

  /// MIME type of [coverArtBytes] (typically `image/webp`).
  final String? coverArtMimeType;

  /// Optional track title read from embedded audio tags (TIT2 / ©nam / TITLE).
  final String? detectedTitle;

  /// Optional artist/speaker read from embedded audio tags (TPE1 / ©ART / ARTIST).
  final String? detectedArtist;

  /// Original byte size prior to compression.
  final int originalByteSize;

  /// Final byte size after compression.
  final int compressedByteSize;

  /// Ratio of storage bytes saved (0.0 to 1.0).
  double get savingsRatio => originalByteSize > 0
      ? (1.0 - (compressedByteSize / originalByteSize)).clamp(0.0, 1.0)
      : 0.0;

  /// Human-readable savings percentage string.
  String get savingsPercent => '${(savingsRatio * 100).toStringAsFixed(1)}%';
}

/// Global unified attachment and image compression strategy.
///
/// Converts images to modern high-efficiency WebP format and compresses
/// them to a 100 KB budget. Large animations retain sampled frames and timing.
class AttachmentCompressionService {
  AttachmentCompressionService._();

  /// Default ceiling for compressed image size: 100 KB (102,400 bytes).
  static const int defaultMaxSizeBytes = 100 * 1024;

  /// Default maximum dimension for general image uploads (posts, notes, chats).
  static const int defaultMaxDimension = 1600;

  /// Default maximum dimension for profile avatars (512x512).
  static const int avatarMaxDimension = 512;

  /// Target compressed size budget for audio clips (2 MB).
  static const int defaultMaxAudioBytes = 2 * 1024 * 1024;

  /// Hard upper upload ceiling for audio files (20 MB).
  static const int hardMaxAudioBytes = 20 * 1024 * 1024;

  /// Computes a SHA-256 hex digest without blocking the UI thread:
  /// - Web: hardware-accelerated `window.crypto.subtle.digest('SHA-256', ...)`.
  /// - Native: background Dart isolate via `compute` for payloads > 64 KB.
  static Future<String> computeSha256Hex(Uint8List bytes) async {
    if (kIsWeb) {
      final nativeHex = await browser_audio_codec.computeSha256HexInBrowser(
        bytes,
      );
      if (nativeHex != null && nativeHex.isNotEmpty) return nativeHex;
      await Future<void>.delayed(Duration.zero);
      return sha256.convert(bytes).toString();
    }
    if (bytes.length > 64 * 1024) {
      return compute(_sha256HexSync, bytes);
    }
    return sha256.convert(bytes).toString();
  }

  static String _sha256HexSync(Uint8List bytes) =>
      sha256.convert(bytes).toString();

  /// Checks if a file name represents an image by extension.
  static bool isImageFileName(String filename) {
    final lower = filename.toLowerCase().trim();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp') ||
        lower.endsWith('.tif') ||
        lower.endsWith('.tiff') ||
        lower.endsWith('.heic') ||
        lower.endsWith('.heif');
  }

  /// Checks if a MIME type represents a raster image.
  static bool isImageMime(String? mimeType) {
    if (mimeType == null) return false;
    final lower = mimeType.toLowerCase().trim();
    return lower.startsWith('image/') && !lower.contains('svg');
  }

  /// Detects a raster image MIME type directly from magic header bytes.
  static String? detectImageMime(Uint8List data) => _detectImageMime(data);

  /// Checks if a file name represents a supported audio clip by extension.
  static bool isAudioFileName(String filename) {
    final lower = filename.toLowerCase().trim();
    return lower.endsWith('.mp3') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.ogg') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.flac');
  }

  /// Checks if a MIME type represents an audio attachment.
  static bool isAudioMime(String? mimeType) {
    if (mimeType == null) return false;
    return mimeType.toLowerCase().trim().startsWith('audio/');
  }

  /// Compresses and formats any image attachment to WebP under [maxSizeBytes] (< 100 KB),
  /// and compresses audio attachments (WAV downmixing/downsampling, MP3 ID3 bloat
  /// stripping, and browser WebAudio downsampling) before preview or upload.
  static Future<CompressedAttachment> compressAttachment({
    required Uint8List bytes,
    required String filename,
    String? mimeType,
    int maxSizeBytes = defaultMaxSizeBytes,
    int maxDimension = defaultMaxDimension,
    bool isAvatar = false,
  }) async {
    final int originalLength = bytes.length;
    final String? detectedImageMime = _detectImageMime(bytes);
    final bool appearsToBeImage =
        detectedImageMime != null ||
        isImageFileName(filename) ||
        isImageMime(mimeType);
    final bool appearsToBeAudio =
        !appearsToBeImage &&
        (isAudioFileName(filename) || isAudioMime(mimeType));

    if (maxSizeBytes < 1 || maxDimension < 1) {
      throw ArgumentError('Invalid image budget.');
    }
    if (bytes.isEmpty) throw const FormatException('Attachment is empty.');
    if (appearsToBeAudio) {
      return compressAudio(
        bytes: bytes,
        filename: filename,
        mimeType: mimeType,
      );
    }
    if (!appearsToBeImage) {
      return CompressedAttachment(
        bytes: bytes,
        filename: filename,
        mimeType: mimeType ?? _guessNonImageMime(filename),
        isImage: false,
        originalByteSize: originalLength,
        compressedByteSize: originalLength,
      );
    }

    final dimension = isAvatar ? avatarMaxDimension : maxDimension;
    if (bytes.length <= maxSizeBytes) {
      final webpInfo = img.WebPDecoder().startDecode(bytes);
      if (webpInfo != null &&
          math.max(webpInfo.width, webpInfo.height) <= dimension) {
        final dot = filename.lastIndexOf('.');
        return CompressedAttachment(
          bytes: bytes,
          filename: '${dot > 0 ? filename.substring(0, dot) : filename}.webp',
          mimeType: 'image/webp',
          isImage: true,
          originalByteSize: originalLength,
          compressedByteSize: bytes.length,
        );
      }
    }
    final params = _CompressionParams(
      rawBytes: bytes,
      maxSizeBytes: maxSizeBytes,
      maxDimension: dimension,
    );
    Uint8List optimized;
    try {
      optimized =
          await browser_codec.compressStaticImage(
            bytes,
            dimension,
            maxSizeBytes,
          ) ??
          await compute(_compressInIsolate, params);
    } on _PlatformDecodeRequired {
      // Use the platform's image codec for large animations and formats such
      // as HEIC where the device has a decoder. Read composited frames in order.
      optimized = await _compressWithPlatformCodec(params);
    }
    final dot = filename.lastIndexOf('.');
    return CompressedAttachment(
      bytes: optimized,
      filename: '${dot > 0 ? filename.substring(0, dot) : filename}.webp',
      mimeType: 'image/webp',
      isImage: true,
      originalByteSize: originalLength,
      compressedByteSize: optimized.length,
    );
  }

  static Uint8List _compressInIsolate(_CompressionParams params) =>
      optimizeImageToWebpSync(
        params.rawBytes,
        maxSizeBytes: params.maxSizeBytes,
        maxDimension: params.maxDimension,
      );

  static Uint8List optimizeImageToWebpSync(
    Uint8List rawBytes, {
    int maxSizeBytes = defaultMaxSizeBytes,
    int maxDimension = defaultMaxDimension,
  }) {
    final decoder = img.findDecoderForData(rawBytes);
    final info = decoder?.startDecode(rawBytes);
    if (info == null) throw const _PlatformDecodeRequired();
    final dimension = math.max(info.width, info.height);
    if (decoder is img.WebPDecoder &&
        rawBytes.length <= maxSizeBytes &&
        dimension <= maxDimension) {
      return rawBytes;
    }
    // Avoid a full-size RGBA allocation for every frame of a large animation.
    if (info.width * info.height * info.numFrames > 16 * 1024 * 1024) {
      throw const _PlatformDecodeRequired();
    }
    final decoded = decoder!.decode(rawBytes);
    if (decoded == null) throw const _PlatformDecodeRequired();
    return _encodeWithinBudget(
      img.bakeOrientation(decoded),
      maxDimension,
      maxSizeBytes,
    );
  }

  static Future<Uint8List> _compressWithPlatformCodec(
    _CompressionParams params,
  ) async {
    ui.Codec? codec;
    try {
      final info = img
          .findDecoderForData(params.rawBytes)
          ?.startDecode(params.rawBytes);
      // When the Dart decoder requires a fallback, keep the frame working set small.
      final limit = math.min(params.maxDimension, 640);
      final portrait = info != null && info.height > info.width;
      codec = await ui.instantiateImageCodec(
        params.rawBytes,
        targetWidth: portrait ? null : limit,
        targetHeight: portrait ? limit : null,
        allowUpscaling: false,
      );
      final step = (codec.frameCount / 16).ceil();
      img.Image? animation;
      img.Image? sampledFrame;
      for (var i = 0; i < codec.frameCount; i++) {
        final frame = await codec.getNextFrame();
        try {
          if (i % step == 0) {
            final rgba = await frame.image.toByteData(
              format: ui.ImageByteFormat.rawStraightRgba,
            );
            if (rgba == null) {
              throw const FormatException('Unable to read image pixels.');
            }
            sampledFrame = img.Image.fromBytes(
              width: frame.image.width,
              height: frame.image.height,
              bytes: rgba.buffer,
              bytesOffset: rgba.offsetInBytes,
              numChannels: 4,
            );
            if (math.max(sampledFrame.width, sampledFrame.height) > limit) {
              sampledFrame = img.copyResize(
                sampledFrame,
                width: sampledFrame.width >= sampledFrame.height ? limit : null,
                height: sampledFrame.height > sampledFrame.width ? limit : null,
              );
            }
            if (animation == null) {
              animation = sampledFrame;
              animation.loopCount = codec.repetitionCount + 1;
            } else {
              animation.addFrame(sampledFrame);
            }
          }
          sampledFrame!.frameDuration += frame.duration.inMilliseconds;
        } finally {
          frame.image.dispose();
        }
      }
      if (animation == null) {
        throw const FormatException('Image contains no frames.');
      }
      return await compute(_encodeDecoded, (
        animation,
        limit,
        params.maxSizeBytes,
      ));
    } catch (error) {
      debugPrint(
        '[AttachmentCompressionService] Image preparation failed: $error',
      );
      throw const FormatException(
        'This image could not be optimized. Try a JPEG, PNG, WebP or GIF.',
      );
    } finally {
      codec?.dispose();
    }
  }

  static Uint8List _encodeDecoded((img.Image, int, int) input) =>
      _encodeWithinBudget(input.$1, input.$2, input.$3);

  static Uint8List _encodeWithinBudget(
    img.Image image,
    int maxDimension,
    int maxBytes,
  ) {
    if (maxBytes < 1 || maxDimension < 1) {
      throw ArgumentError('Invalid image budget.');
    }
    var current = image;
    var dimension = math.min(maxDimension, math.max(image.width, image.height));
    var quality = 80;
    while (true) {
      if (math.max(current.width, current.height) > dimension) {
        current = img.copyResize(
          current,
          width: current.width >= current.height ? dimension : null,
          height: current.height > current.width ? dimension : null,
          interpolation: img.Interpolation.average,
        );
      }
      final encoded = img.encodeWebP(
        current,
        lossless: false,
        quality: quality,
        method: 2,
      );
      if (encoded.length <= maxBytes) return encoded;
      if (dimension <= 1) {
        throw const FormatException('Image exceeds the storage budget.');
      }
      dimension = math.max(1, (dimension * 0.75).floor());
      quality = math.max(35, quality - 10);
    }
  }

  static String _guessNonImageMime(String filename) {
    final lower = filename.toLowerCase().trim();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.csv')) return 'text/csv';
    if (lower.endsWith('.txt')) return 'text/plain';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.m4a')) return 'audio/mp4';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.wav')) return 'audio/wav';
    if (lower.endsWith('.aac')) return 'audio/aac';
    if (lower.endsWith('.ogg')) return 'audio/ogg';
    if (lower.endsWith('.flac')) return 'audio/flac';
    return 'application/octet-stream';
  }

  /// Optimizes an audio attachment before loading into preview or uploading to
  /// Supabase Storage:
  /// - Strips oversized ID3v2 album-art / ID3v1 metadata bloat from MP3 files.
  /// - Downmixes stereo/multi-channel PCM WAV files to mono and progressively
  ///   downsamples (22.05 kHz -> 16 kHz -> 11.025 kHz 8-bit) to fit [maxSizeBytes].
  /// - Uses Web Audio API decoding on Web when available for other formats.
  static Future<CompressedAttachment> compressAudio({
    required Uint8List bytes,
    required String filename,
    String? mimeType,
    int maxSizeBytes = defaultMaxAudioBytes,
  }) async {
    if (bytes.isEmpty) {
      throw const FormatException('Audio attachment is empty.');
    }
    if (bytes.length > hardMaxAudioBytes) {
      throw const FormatException('Audio attachment exceeds the 20 MB limit.');
    }
    final int originalLength = bytes.length;
    final String fallbackMime =
        (mimeType != null && mimeType.trim().isNotEmpty)
            ? mimeType.trim()
            : _guessNonImageMime(filename);

    if (kIsWeb) {
      // Yield a frame so spinners/buttons paint before decoding bytes on Web.
      await Future<void>.delayed(Duration.zero);
    }
    // 1. Try pure-Dart isolate-friendly optimization first (WAV PCM & MP3 tags).
    final _AudioOptimizationResult pureResult = await compute(
      _optimizeAudioInIsolate,
      _AudioCompressionParams(
        rawBytes: bytes,
        filename: filename,
        mimeType: fallbackMime,
        maxSizeBytes: maxSizeBytes,
        skipHeavyWavResample: kIsWeb && bytes.length > 512 * 1024,
      ),
    );

    Uint8List bestBytes = pureResult.bytes;
    String bestFilename = pureResult.filename;
    String bestMime = pureResult.mimeType;
    int? durationSeconds = pureResult.durationSeconds;

    // 2. Compress extracted album artwork (if embedded in MP3/M4A/FLAC) into a
    //    crisp, lightweight WebP thumbnail (<= 60 KB, 512px) for fast preview
    //    and storage upload.
    Uint8List? compressedCoverBytes;
    String? compressedCoverMime;
    final rawCover = pureResult.coverArtBytes;
    if (rawCover != null && rawCover.isNotEmpty) {
      try {
        final coverExt = _extensionForImageMime(pureResult.coverArtMimeType);
        final optimizedCover = await compressAttachment(
          bytes: rawCover,
          filename: 'album_cover.$coverExt',
          mimeType: pureResult.coverArtMimeType,
          maxSizeBytes: 60 * 1024,
          maxDimension: avatarMaxDimension,
        );
        compressedCoverBytes = optimizedCover.bytes;
        compressedCoverMime = optimizedCover.mimeType;
      } catch (_) {
        if (rawCover.length <= 256 * 1024) {
          compressedCoverBytes = rawCover;
          compressedCoverMime =
              pureResult.coverArtMimeType ?? _detectImageMime(rawCover);
        }
      }
    }

    // 3. On Web, optionally leverage Web Audio API for additional savings or
    //    accurate duration extraction when pure-Dart didn't already shrink WAV.
    if (kIsWeb) {
      final browserResult = await browser_audio_codec.compressAudioInBrowser(
        bestBytes,
        bestFilename,
        maxSizeBytes,
      );
      if (browserResult != null) {
        durationSeconds ??= browserResult.durationSeconds;
        if (browserResult.bytes.length < bestBytes.length) {
          bestBytes = browserResult.bytes;
          bestFilename = browserResult.filename;
          bestMime = browserResult.mimeType;
        }
      }
    }

    return CompressedAttachment(
      bytes: bestBytes,
      filename: bestFilename,
      mimeType: bestMime,
      isImage: false,
      isAudio: true,
      durationSeconds: durationSeconds,
      coverArtBytes: compressedCoverBytes,
      coverArtMimeType: compressedCoverMime,
      detectedTitle: pureResult.detectedTitle,
      detectedArtist: pureResult.detectedArtist,
      originalByteSize: originalLength,
      compressedByteSize: bestBytes.length,
    );
  }

  /// Synchronous pure-Dart audio optimizer (exposed for testing & isolates).
  static ({
    Uint8List bytes,
    String filename,
    String mimeType,
    int? durationSeconds,
    Uint8List? coverArtBytes,
    String? coverArtMimeType,
    String? detectedTitle,
    String? detectedArtist,
  }) optimizeAudioSync(
    Uint8List rawBytes, {
    required String filename,
    String? mimeType,
    int maxSizeBytes = defaultMaxAudioBytes,
  }) {
    final res = _optimizeAudioInIsolate(
      _AudioCompressionParams(
        rawBytes: rawBytes,
        filename: filename,
        mimeType: mimeType ?? _guessNonImageMime(filename),
        maxSizeBytes: maxSizeBytes,
      ),
    );
    return (
      bytes: res.bytes,
      filename: res.filename,
      mimeType: res.mimeType,
      durationSeconds: res.durationSeconds,
      coverArtBytes: res.coverArtBytes,
      coverArtMimeType: res.coverArtMimeType,
      detectedTitle: res.detectedTitle,
      detectedArtist: res.detectedArtist,
    );
  }

  static _AudioOptimizationResult _optimizeAudioInIsolate(
    _AudioCompressionParams params,
  ) {
    final bytes = params.rawBytes;
    final lower = params.filename.toLowerCase().trim();

    // Extract embedded album art & title/artist metadata BEFORE stripping tags.
    final meta = _extractAudioMetadata(bytes);

    // Detect RIFF/WAVE header regardless of extension
    final bool isWav =
        bytes.length >= 44 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x41 &&
        bytes[10] == 0x56 &&
        bytes[11] == 0x45;
    if (isWav && !params.skipHeavyWavResample) {
      final wavOut = _compressWavPcm(bytes, params.maxSizeBytes);
      if (wavOut != null) {
        final dot = params.filename.lastIndexOf('.');
        final base = dot > 0 ? params.filename.substring(0, dot) : params.filename;
        return _AudioOptimizationResult(
          bytes: wavOut.bytes.length < bytes.length ? wavOut.bytes : bytes,
          filename: '$base.wav',
          mimeType: 'audio/wav',
          durationSeconds: wavOut.durationSeconds,
          coverArtBytes: meta.coverBytes,
          coverArtMimeType: meta.coverMime,
          detectedTitle: meta.title,
          detectedArtist: meta.artist,
        );
      }
    }

    // Strip bloated ID3v2 (album art) and ID3v1 metadata from MP3 files
    final bool isMp3 =
        lower.endsWith('.mp3') ||
        params.mimeType.toLowerCase().contains('mpeg') ||
        (bytes.length >= 10 &&
            bytes[0] == 0x49 &&
            bytes[1] == 0x44 &&
            bytes[2] == 0x33);
    if (isMp3) {
      final stripped = _stripMp3MetadataBloat(bytes);
      if (stripped.length < bytes.length) {
        return _AudioOptimizationResult(
          bytes: stripped,
          filename: params.filename,
          mimeType: 'audio/mpeg',
          durationSeconds: null,
          coverArtBytes: meta.coverBytes,
          coverArtMimeType: meta.coverMime,
          detectedTitle: meta.title,
          detectedArtist: meta.artist,
        );
      }
    }

    return _AudioOptimizationResult(
      bytes: bytes,
      filename: params.filename,
      mimeType: params.mimeType,
      durationSeconds: null,
      coverArtBytes: meta.coverBytes,
      coverArtMimeType: meta.coverMime,
      detectedTitle: meta.title,
      detectedArtist: meta.artist,
    );
  }

  /// Extracts embedded album artwork and track metadata from MP3 (ID3v2.2/2.3/2.4),
  /// MP4/M4A (`covr` / `©nam` / `©ART`), FLAC (`PICTURE` / `VORBIS_COMMENT`),
  /// Ogg Vorbis/Opus (`METADATA_BLOCK_PICTURE`), and WAV (`id3 ` chunk).
  static ({
    Uint8List? coverBytes,
    String? coverMime,
    String? title,
    String? artist,
  }) _extractAudioMetadata(Uint8List bytes) {
    try {
      if (bytes.length >= 10 &&
          bytes[0] == 0x49 &&
          bytes[1] == 0x44 &&
          bytes[2] == 0x33) {
        return _extractId3v2Metadata(bytes);
      }
      if (bytes.length >= 12 &&
          bytes[4] == 0x66 &&
          bytes[5] == 0x74 &&
          bytes[6] == 0x79 &&
          bytes[7] == 0x70) {
        return _extractMp4Metadata(bytes);
      }
      if (bytes.length >= 8 &&
          bytes[0] == 0x66 &&
          bytes[1] == 0x4C &&
          bytes[2] == 0x61 &&
          bytes[3] == 0x43) {
        return _extractFlacMetadata(bytes);
      }
      if (bytes.length >= 32 &&
          bytes[0] == 0x4F &&
          bytes[1] == 0x67 &&
          bytes[2] == 0x67 &&
          bytes[3] == 0x53) {
        return _extractOggMetadata(bytes);
      }
      if (bytes.length >= 44 &&
          bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x41 &&
          bytes[10] == 0x56 &&
          bytes[11] == 0x45) {
        return _extractWavId3Metadata(bytes);
      }
    } catch (_) {}
    return (coverBytes: null, coverMime: null, title: null, artist: null);
  }

  static int _synchsafe32(Uint8List b, int off) =>
      ((b[off] & 0x7F) << 21) |
      ((b[off + 1] & 0x7F) << 14) |
      ((b[off + 2] & 0x7F) << 7) |
      (b[off + 3] & 0x7F);

  static int _uint32BE(Uint8List b, int off) =>
      (b[off] << 24) |
      (b[off + 1] << 16) |
      (b[off + 2] << 8) |
      b[off + 3];

  static int _uint32LE(Uint8List b, int off) =>
      b[off] |
      (b[off + 1] << 8) |
      (b[off + 2] << 16) |
      (b[off + 3] << 24);

  static Uint8List _undoUnsync(Uint8List src) {
    final out = BytesBuilder(copy: false);
    for (int i = 0; i < src.length; i++) {
      out.addByte(src[i]);
      if (src[i] == 0xFF && i + 1 < src.length && src[i + 1] == 0x00) {
        i++;
      }
    }
    return out.takeBytes();
  }

  static String? _detectImageMime(Uint8List data) {
    if (data.length >= 3 &&
        data[0] == 0xFF &&
        data[1] == 0xD8 &&
        data[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (data.length >= 8 &&
        data[0] == 0x89 &&
        data[1] == 0x50 &&
        data[2] == 0x4E &&
        data[3] == 0x47) {
      return 'image/png';
    }
    if (data.length >= 12 &&
        data[0] == 0x52 &&
        data[1] == 0x49 &&
        data[2] == 0x46 &&
        data[3] == 0x46 &&
        data[8] == 0x57 &&
        data[9] == 0x45 &&
        data[10] == 0x42 &&
        data[11] == 0x50) {
      return 'image/webp';
    }
    if (data.length >= 6 &&
        data[0] == 0x47 &&
        data[1] == 0x49 &&
        data[2] == 0x46 &&
        data[3] == 0x38) {
      return 'image/gif';
    }
    return null;
  }

  static String _extensionForImageMime(String? mime) {
    final lower = (mime ?? '').toLowerCase();
    if (lower.contains('png')) return 'png';
    if (lower.contains('webp')) return 'webp';
    if (lower.contains('gif')) return 'gif';
    return 'jpg';
  }

  static int _findImageMagicOffset(Uint8List data, int start) {
    final limit = math.min(data.length, start + 512);
    for (int i = start; i + 4 <= limit; i++) {
      if (data[i] == 0xFF && data[i + 1] == 0xD8 && data[i + 2] == 0xFF) {
        return i;
      }
      if (data[i] == 0x89 &&
          data[i + 1] == 0x50 &&
          data[i + 2] == 0x4E &&
          data[i + 3] == 0x47) {
        return i;
      }
      if (i + 12 <= data.length &&
          data[i] == 0x52 &&
          data[i + 1] == 0x49 &&
          data[i + 2] == 0x46 &&
          data[i + 3] == 0x46 &&
          data[i + 8] == 0x57 &&
          data[i + 9] == 0x45 &&
          data[i + 10] == 0x42 &&
          data[i + 11] == 0x50) {
        return i;
      }
    }
    return -1;
  }

  static String? _decodeId3Text(Uint8List frame) {
    if (frame.length < 2) return null;
    final int enc = frame[0];
    final payload = Uint8List.sublistView(frame, 1);
    String decoded;
    if (enc == 3) {
      decoded = utf8.decode(payload, allowMalformed: true);
    } else if (enc == 0) {
      decoded = latin1.decode(payload, allowInvalid: true);
    } else if (enc == 1 || enc == 2) {
      int start = 0;
      bool littleEndian = false;
      if (payload.length >= 2) {
        if (payload[0] == 0xFF && payload[1] == 0xFE) {
          littleEndian = true;
          start = 2;
        } else if (payload[0] == 0xFE && payload[1] == 0xFF) {
          littleEndian = false;
          start = 2;
        }
      }
      final units = <int>[];
      for (int i = start; i + 1 < payload.length; i += 2) {
        final unit = littleEndian
            ? (payload[i] | (payload[i + 1] << 8))
            : ((payload[i] << 8) | payload[i + 1]);
        if (unit == 0) break;
        units.add(unit);
      }
      decoded = String.fromCharCodes(units);
    } else {
      return null;
    }
    final cleaned = decoded.replaceAll('\u0000', '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  static ({
    Uint8List? coverBytes,
    String? coverMime,
    String? title,
    String? artist,
  }) _extractId3v2Metadata(Uint8List bytes) {
    final int major = bytes[3];
    if (major < 2 || major > 4) {
      return (coverBytes: null, coverMime: null, title: null, artist: null);
    }
    final int flags = bytes[5];
    final int tagSize = _synchsafe32(bytes, 6);
    final int tagEnd = math.min(bytes.length, 10 + tagSize);
    if (tagEnd <= 10) {
      return (coverBytes: null, coverMime: null, title: null, artist: null);
    }

    Uint8List tag = Uint8List.sublistView(bytes, 10, tagEnd);
    final bool globalUnsync = (flags & 0x80) != 0;
    if (globalUnsync && major < 4) {
      tag = _undoUnsync(tag);
    }

    int pos = 0;
    if ((flags & 0x40) != 0 && tag.length >= 4) {
      final int extSize = major == 4
          ? _synchsafe32(tag, 0)
          : (_uint32BE(tag, 0) + 4);
      if (extSize > 0 && extSize < tag.length) {
        pos = extSize;
      }
    }

    Uint8List? coverBytes;
    String? coverMime;
    int bestPicPriority = 999;
    String? title;
    String? artist;

    while (pos < tag.length) {
      if (tag[pos] == 0) break;

      late final String frameId;
      late final int frameSize;
      int frameFlags = 0;
      late final int bodyStart;

      if (major == 2) {
        if (pos + 6 > tag.length) break;
        frameId = String.fromCharCodes(tag.sublist(pos, pos + 3));
        frameSize = (tag[pos + 3] << 16) | (tag[pos + 4] << 8) | tag[pos + 5];
        bodyStart = pos + 6;
      } else {
        if (pos + 10 > tag.length) break;
        frameId = String.fromCharCodes(tag.sublist(pos, pos + 4));
        if (major == 4) {
          final bool highBit =
              (tag[pos + 4] | tag[pos + 5] | tag[pos + 6] | tag[pos + 7]) >=
              0x80;
          final int ss = _synchsafe32(tag, pos + 4);
          final int be = _uint32BE(tag, pos + 4);
          if (highBit) {
            frameSize = be;
          } else if (pos + 10 + ss <= tag.length) {
            frameSize = ss;
          } else {
            frameSize = be;
          }
        } else {
          frameSize = _uint32BE(tag, pos + 4);
        }
        frameFlags = (tag[pos + 8] << 8) | tag[pos + 9];
        bodyStart = pos + 10;
      }

      if (frameSize <= 0 || bodyStart + frameSize > tag.length) break;
      Uint8List body = Uint8List.sublistView(tag, bodyStart, bodyStart + frameSize);
      pos = bodyStart + frameSize;

      if (major == 4) {
        final bool hasDli = (frameFlags & 0x0001) != 0;
        final bool frameUnsync = globalUnsync || (frameFlags & 0x0002) != 0;
        if (hasDli && body.length > 4) {
          body = Uint8List.sublistView(body, 4);
        }
        if (frameUnsync) {
          body = _undoUnsync(body);
        }
      }

      if ((frameId == 'TIT2' || frameId == 'TT2') && title == null) {
        title = _decodeId3Text(body);
      } else if ((frameId == 'TPE1' || frameId == 'TP1') && artist == null) {
        artist = _decodeId3Text(body);
      } else if (frameId == 'APIC' || frameId == 'PIC') {
        if (body.length < 16) continue;
        final int enc = body[0];
        String? declaredMime;
        int picType = 0;
        int descStart;

        if (frameId == 'PIC') {
          if (body.length < 8) continue;
          final fmt = String.fromCharCodes(body.sublist(1, 4)).toUpperCase();
          declaredMime = fmt == 'PNG' ? 'image/png' : 'image/jpeg';
          picType = body[4];
          descStart = 5;
        } else {
          int mimeEnd = 1;
          while (mimeEnd < body.length && body[mimeEnd] != 0) {
            mimeEnd++;
          }
          if (mimeEnd + 2 >= body.length) continue;
          declaredMime = latin1
              .decode(body.sublist(1, mimeEnd), allowInvalid: true)
              .trim();
          picType = body[mimeEnd + 1];
          descStart = mimeEnd + 2;
        }

        int imgStart = descStart;
        if (enc == 1 || enc == 2) {
          while (imgStart + 1 < body.length &&
              !(body[imgStart] == 0 && body[imgStart + 1] == 0)) {
            imgStart += 2;
          }
          imgStart += 2;
        } else {
          while (imgStart < body.length && body[imgStart] != 0) {
            imgStart++;
          }
          imgStart += 1;
        }

        Uint8List? candidate;
        String? detectedMime;
        if (imgStart < body.length) {
          final slice = Uint8List.sublistView(body, imgStart);
          detectedMime = _detectImageMime(slice);
          if (detectedMime != null) {
            candidate = slice;
          }
        }
        if (candidate == null) {
          final magicAt = _findImageMagicOffset(body, descStart);
          if (magicAt >= 0 && magicAt < body.length) {
            final slice = Uint8List.sublistView(body, magicAt);
            detectedMime = _detectImageMime(slice);
            if (detectedMime != null) {
              candidate = slice;
            }
          }
        }
        if (candidate != null && candidate.length >= 64) {
          final int priority = picType == 3 ? 0 : (picType == 0 ? 1 : 2);
          if (priority < bestPicPriority) {
            bestPicPriority = priority;
            coverBytes = Uint8List.fromList(candidate);
            coverMime =
                detectedMime ??
                (declaredMime.contains('/') ? declaredMime : 'image/jpeg');
          }
        }
      }
    }

    return (
      coverBytes: coverBytes,
      coverMime: coverMime,
      title: title,
      artist: artist,
    );
  }

  static ({
    Uint8List? coverBytes,
    String? coverMime,
    String? title,
    String? artist,
  }) _extractMp4Metadata(Uint8List bytes) {
    Uint8List? coverBytes;
    String? coverMime;
    String? title;
    String? artist;

    void walk(int start, int end, {String? parentAtom}) {
      int pos = start;
      while (pos + 8 <= end) {
        int boxSize = _uint32BE(bytes, pos);
        int headerLen = 8;
        if (boxSize == 1) {
          if (pos + 16 > end) break;
          final hi = _uint32BE(bytes, pos + 8);
          final lo = _uint32BE(bytes, pos + 12);
          if (hi != 0) break;
          boxSize = lo;
          headerLen = 16;
        } else if (boxSize == 0) {
          boxSize = end - pos;
        }
        if (boxSize < headerLen || pos + boxSize > end) break;

        final int b0 = bytes[pos + 4];
        final int b1 = bytes[pos + 5];
        final int b2 = bytes[pos + 6];
        final int b3 = bytes[pos + 7];
        final String atom = String.fromCharCodes(<int>[b0, b1, b2, b3]);
        final int payloadStart = pos + headerLen;
        final int boxEnd = pos + boxSize;

        if (atom == 'moov' || atom == 'udta' || atom == 'ilst') {
          walk(payloadStart, boxEnd, parentAtom: atom);
        } else if (atom == 'meta') {
          // ISO BMFF writes `meta` as a FullBox (4-byte version/flags header),
          // whereas some QuickTime encoders write child atoms immediately.
          bool isFullBox = true;
          if (payloadStart + 8 <= boxEnd) {
            final directChild = String.fromCharCodes(
              bytes.sublist(payloadStart + 4, payloadStart + 8),
            );
            if (directChild == 'hdlr' || directChild == 'ilst') {
              isFullBox = false;
            }
          }
          final int childStart = isFullBox ? payloadStart + 4 : payloadStart;
          if (childStart < boxEnd) {
            walk(childStart, boxEnd, parentAtom: 'meta');
          }
        } else if (atom == 'covr' ||
            (b0 == 0xA9 && b1 == 0x6E && b2 == 0x61 && b3 == 0x6D) ||
            (b0 == 0xA9 && b1 == 0x41 && b2 == 0x52 && b3 == 0x54)) {
          final tagKey = atom == 'covr'
              ? 'covr'
              : (b1 == 0x6E ? 'title' : 'artist');
          walk(payloadStart, boxEnd, parentAtom: tagKey);
        } else if (atom == 'data' && parentAtom != null) {
          if (payloadStart + 8 < boxEnd) {
            final int dataType = _uint32BE(bytes, payloadStart);
            final dataPayload = Uint8List.sublistView(
              bytes,
              payloadStart + 8,
              boxEnd,
            );
            if (parentAtom == 'covr' && coverBytes == null) {
              final detected = _detectImageMime(dataPayload);
              if (detected != null || dataType == 13 || dataType == 14) {
                coverBytes = Uint8List.fromList(dataPayload);
                coverMime =
                    detected ?? (dataType == 14 ? 'image/png' : 'image/jpeg');
              }
            } else if (parentAtom == 'title' && title == null) {
              final s = utf8
                  .decode(dataPayload, allowMalformed: true)
                  .replaceAll('\u0000', '')
                  .trim();
              if (s.isNotEmpty) title = s;
            } else if (parentAtom == 'artist' && artist == null) {
              final s = utf8
                  .decode(dataPayload, allowMalformed: true)
                  .replaceAll('\u0000', '')
                  .trim();
              if (s.isNotEmpty) artist = s;
            }
          }
        }

        pos = boxEnd;
      }
    }

    walk(0, bytes.length);
    return (
      coverBytes: coverBytes,
      coverMime: coverMime,
      title: title,
      artist: artist,
    );
  }

  static ({
    Uint8List? coverBytes,
    String? coverMime,
    String? title,
    String? artist,
  }) _extractFlacMetadata(Uint8List bytes) {
    Uint8List? coverBytes;
    String? coverMime;
    int bestPriority = 999;
    String? title;
    String? artist;

    int pos = 4;
    while (pos + 4 <= bytes.length) {
      final int header = bytes[pos];
      final bool isLast = (header & 0x80) != 0;
      final int blockType = header & 0x7F;
      final int len =
          (bytes[pos + 1] << 16) | (bytes[pos + 2] << 8) | bytes[pos + 3];
      pos += 4;
      if (pos + len > bytes.length) break;

      if (blockType == 6 && len >= 32) {
        int c = pos;
        final int picType = _uint32BE(bytes, c);
        c += 4;
        final int mimeLen = _uint32BE(bytes, c);
        c += 4;
        if (c + mimeLen + 4 <= pos + len) {
          final declaredMime = latin1
              .decode(bytes.sublist(c, c + mimeLen), allowInvalid: true)
              .trim();
          c += mimeLen;
          final int descLen = _uint32BE(bytes, c);
          c += 4 + descLen + 16;
          if (c + 4 <= pos + len) {
            final int imgLen = _uint32BE(bytes, c);
            c += 4;
            if (imgLen > 0 && c + imgLen <= pos + len) {
              final slice = Uint8List.sublistView(bytes, c, c + imgLen);
              final detected = _detectImageMime(slice);
              if (detected != null) {
                final priority = picType == 3 ? 0 : 1;
                if (priority < bestPriority) {
                  bestPriority = priority;
                  coverBytes = Uint8List.fromList(slice);
                  coverMime =
                      detected.isNotEmpty ? detected : declaredMime;
                }
              }
            }
          }
        }
      } else if (blockType == 4 && len >= 8) {
        int c = pos;
        final int vendorLen = _uint32LE(bytes, c);
        c += 4 + vendorLen;
        if (c + 4 <= pos + len) {
          final int count = _uint32LE(bytes, c);
          c += 4;
          for (int i = 0; i < count && c + 4 <= pos + len; i++) {
            final int entryLen = _uint32LE(bytes, c);
            c += 4;
            if (c + entryLen > pos + len) break;
            final entry = utf8.decode(
              bytes.sublist(c, c + entryLen),
              allowMalformed: true,
            );
            c += entryLen;
            final eq = entry.indexOf('=');
            if (eq > 0) {
              final key = entry.substring(0, eq).toUpperCase().trim();
              final val = entry.substring(eq + 1).trim();
              if (key == 'TITLE' && val.isNotEmpty && title == null) {
                title = val;
              } else if (key == 'ARTIST' && val.isNotEmpty && artist == null) {
                artist = val;
              }
            }
          }
        }
      }

      pos += len;
      if (isLast) break;
    }

    return (
      coverBytes: coverBytes,
      coverMime: coverMime,
      title: title,
      artist: artist,
    );
  }

  static ({
    Uint8List? coverBytes,
    String? coverMime,
    String? title,
    String? artist,
  }) _extractWavId3Metadata(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    int offset = 12;
    while (offset + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes.sublist(offset, offset + 4))
          .toLowerCase();
      final chunkSize = view.getUint32(offset + 4, Endian.little);
      final payloadStart = offset + 8;
      if (payloadStart > bytes.length) break;
      final safeSize = math.min(chunkSize, bytes.length - payloadStart);
      if (id == 'id3 ' && safeSize >= 10) {
        final slice = Uint8List.sublistView(
          bytes,
          payloadStart,
          payloadStart + safeSize,
        );
        if (slice[0] == 0x49 && slice[1] == 0x44 && slice[2] == 0x33) {
          return _extractId3v2Metadata(slice);
        }
      }
      offset = payloadStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }
    return (coverBytes: null, coverMime: null, title: null, artist: null);
  }

  static ({
    Uint8List? coverBytes,
    String? coverMime,
    String? title,
    String? artist,
  }) _extractOggMetadata(Uint8List bytes) {
    // Reassemble comment packet from first few OggS pages (bounded to 512 KB).
    final int scanLimit = math.min(bytes.length, 512 * 1024);
    final payload = BytesBuilder(copy: false);
    int pos = 0;
    int pages = 0;
    while (pos + 27 <= scanLimit && pages < 12) {
      if (bytes[pos] != 0x4F ||
          bytes[pos + 1] != 0x67 ||
          bytes[pos + 2] != 0x67 ||
          bytes[pos + 3] != 0x53) {
        break;
      }
      final int segCount = bytes[pos + 26];
      if (pos + 27 + segCount > scanLimit) break;
      int bodyLen = 0;
      for (int i = 0; i < segCount; i++) {
        bodyLen += bytes[pos + 27 + i];
      }
      final int bodyStart = pos + 27 + segCount;
      if (bodyStart + bodyLen > scanLimit) break;
      if (pages >= 1) {
        payload.add(Uint8List.sublistView(bytes, bodyStart, bodyStart + bodyLen));
      }
      pos = bodyStart + bodyLen;
      pages++;
    }
    final commentStream = payload.takeBytes();
    if (commentStream.length < 16) {
      return (coverBytes: null, coverMime: null, title: null, artist: null);
    }

    int c = -1;
    // Vorbis comment header: 0x03 + "vorbis"
    for (int i = 0; i + 7 < math.min(commentStream.length, 128); i++) {
      if (commentStream[i] == 0x03 &&
          commentStream[i + 1] == 0x76 &&
          commentStream[i + 2] == 0x6F &&
          commentStream[i + 3] == 0x72 &&
          commentStream[i + 4] == 0x62 &&
          commentStream[i + 5] == 0x69 &&
          commentStream[i + 6] == 0x73) {
        c = i + 7;
        break;
      }
      // OpusTags header
      if (i + 8 < commentStream.length &&
          String.fromCharCodes(commentStream.sublist(i, i + 8)) == 'OpusTags') {
        c = i + 8;
        break;
      }
    }
    if (c < 0 || c + 8 > commentStream.length) {
      return (coverBytes: null, coverMime: null, title: null, artist: null);
    }

    final int vendorLen = _uint32LE(commentStream, c);
    c += 4 + vendorLen;
    if (c + 4 > commentStream.length) {
      return (coverBytes: null, coverMime: null, title: null, artist: null);
    }
    final int count = math.min(_uint32LE(commentStream, c), 128);
    c += 4;

    Uint8List? coverBytes;
    String? coverMime;
    String? title;
    String? artist;

    for (int i = 0; i < count && c + 4 <= commentStream.length; i++) {
      final int entryLen = _uint32LE(commentStream, c);
      c += 4;
      if (entryLen <= 0 || c + entryLen > commentStream.length) break;
      final entry = utf8.decode(
        Uint8List.sublistView(commentStream, c, c + entryLen),
        allowMalformed: true,
      );
      c += entryLen;
      final eq = entry.indexOf('=');
      if (eq <= 0) continue;
      final key = entry.substring(0, eq).toUpperCase().trim();
      final val = entry.substring(eq + 1).trim();
      if (key == 'TITLE' && val.isNotEmpty && title == null) {
        title = val;
      } else if (key == 'ARTIST' && val.isNotEmpty && artist == null) {
        artist = val;
      } else if (key == 'METADATA_BLOCK_PICTURE' &&
          val.isNotEmpty &&
          coverBytes == null) {
        try {
          final picBlock = base64Decode(val);
          if (picBlock.length >= 32) {
            int p = 4; // skip picType
            final int mimeLen = _uint32BE(picBlock, p);
            p += 4;
            if (p + mimeLen + 4 <= picBlock.length) {
              p += mimeLen;
              final int descLen = _uint32BE(picBlock, p);
              p += 4 + descLen + 16;
              if (p + 4 <= picBlock.length) {
                final int imgLen = _uint32BE(picBlock, p);
                p += 4;
                if (imgLen > 0 && p + imgLen <= picBlock.length) {
                  final slice = Uint8List.sublistView(picBlock, p, p + imgLen);
                  final detected = _detectImageMime(slice);
                  if (detected != null) {
                    coverBytes = Uint8List.fromList(slice);
                    coverMime = detected;
                  }
                }
              }
            }
          }
        } catch (_) {}
      }
    }

    return (
      coverBytes: coverBytes,
      coverMime: coverMime,
      title: title,
      artist: artist,
    );
  }

  /// Strips leading ID3v2 metadata/cover-art headers and trailing ID3v1 tags
  /// from MP3 payloads when valid MPEG frame sync follows cleanly.
  static Uint8List _stripMp3MetadataBloat(Uint8List bytes) {
    int start = 0;
    int end = bytes.length;

    // Leading ID3v2 header: 'ID3' + ver(2) + flags(1) + synchsafe size(4)
    if (bytes.length >= 10 &&
        bytes[0] == 0x49 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x33) {
      final int flags = bytes[5];
      final int tagSize =
          ((bytes[6] & 0x7F) << 21) |
          ((bytes[7] & 0x7F) << 14) |
          ((bytes[8] & 0x7F) << 7) |
          (bytes[9] & 0x7F);
      final int headerTotal = 10 + tagSize + ((flags & 0x10) != 0 ? 10 : 0);
      if (headerTotal > 10 && headerTotal + 4 < bytes.length) {
        // Verify MPEG audio frame sync (0xFF followed by top 3 bits 111)
        int syncPos = headerTotal;
        while (syncPos + 2 < bytes.length &&
            syncPos < headerTotal + 64 &&
            !(bytes[syncPos] == 0xFF && (bytes[syncPos + 1] & 0xE0) == 0xE0)) {
          syncPos++;
        }
        if (syncPos + 2 < bytes.length &&
            bytes[syncPos] == 0xFF &&
            (bytes[syncPos + 1] & 0xE0) == 0xE0) {
          start = syncPos;
        }
      }
    }

    // Trailing ID3v1 128-byte tag ('TAG')
    if (end - start > 128 &&
        bytes[end - 128] == 0x54 &&
        bytes[end - 127] == 0x41 &&
        bytes[end - 126] == 0x47) {
      end -= 128;
    }

    if (start > 0 || end < bytes.length) {
      return Uint8List.sublistView(bytes, start, end);
    }
    return bytes;
  }

  /// Parses standard PCM/IEEE-float WAV files, strips non-audio chunks, downmixes
  /// to mono, and progressively downsamples to stay within [maxSizeBytes].
  static ({Uint8List bytes, int? durationSeconds})? _compressWavPcm(
    Uint8List bytes,
    int maxSizeBytes,
  ) {
    try {
      final view = ByteData.sublistView(bytes);
      int offset = 12;
      int? audioFormat;
      int? channels;
      int? sampleRate;
      int? bitsPerSample;
      int? dataOffset;
      int? dataLength;

      while (offset + 8 <= bytes.length) {
        final String id = String.fromCharCodes(
          bytes.sublist(offset, offset + 4),
        );
        final int chunkSize = view.getUint32(offset + 4, Endian.little);
        final int payloadStart = offset + 8;
        if (payloadStart > bytes.length) break;
        final int safeSize = math.min(chunkSize, bytes.length - payloadStart);

        if (id == 'fmt ' && safeSize >= 16) {
          audioFormat = view.getUint16(payloadStart, Endian.little);
          channels = view.getUint16(payloadStart + 2, Endian.little);
          sampleRate = view.getUint32(payloadStart + 4, Endian.little);
          bitsPerSample = view.getUint16(payloadStart + 14, Endian.little);
        } else if (id == 'data' && safeSize > 0) {
          dataOffset = payloadStart;
          dataLength = safeSize;
        }

        // RIFF chunks are word-aligned (padded to even byte boundary)
        offset = payloadStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
      }

      if (audioFormat == null ||
          channels == null ||
          sampleRate == null ||
          bitsPerSample == null ||
          dataOffset == null ||
          dataLength == null) {
        return null;
      }
      // Support PCM (1) and IEEE float (3)
      if ((audioFormat != 1 && audioFormat != 3) ||
          channels < 1 ||
          sampleRate < 4000) {
        return null;
      }
      final int bytesPerSample = bitsPerSample ~/ 8;
      if (bytesPerSample < 1 || bytesPerSample > 4) return null;
      final int frameSize = channels * bytesPerSample;
      final int frameCount = dataLength ~/ frameSize;
      if (frameCount <= 0) return null;

      final int durationSec = math.max(1, (frameCount / sampleRate).round());

      // Decode & mix down to mono normalized Float32 samples
      final mono = Float32List(frameCount);
      int cursor = dataOffset;
      for (int i = 0; i < frameCount; i++) {
        double sum = 0.0;
        for (int ch = 0; ch < channels; ch++) {
          double sample = 0.0;
          if (audioFormat == 3 && bitsPerSample == 32) {
            sample = view.getFloat32(cursor, Endian.little);
          } else if (bitsPerSample == 8) {
            sample = (bytes[cursor] - 128) / 128.0;
          } else if (bitsPerSample == 16) {
            sample = view.getInt16(cursor, Endian.little) / 32768.0;
          } else if (bitsPerSample == 24) {
            int v =
                bytes[cursor] |
                (bytes[cursor + 1] << 8) |
                (bytes[cursor + 2] << 16);
            if ((v & 0x800000) != 0) v |= 0xFF000000;
            sample = v.toSigned(32) / 8388608.0;
          } else if (bitsPerSample == 32) {
            sample = view.getInt32(cursor, Endian.little) / 2147483648.0;
          }
          sum += sample;
          cursor += bytesPerSample;
        }
        mono[i] = (sum / channels).clamp(-1.0, 1.0);
      }

      // Progressive voice/audio compression tiers
      final tiers = <({int rate, int bits})>[
        (rate: math.min(sampleRate, 22050), bits: 16),
        (rate: math.min(sampleRate, 16000), bits: 16),
        (rate: math.min(sampleRate, 11025), bits: 8),
      ];

      Uint8List? best;
      for (final tier in tiers) {
        final resampled = _resampleMonoLinear(mono, sampleRate, tier.rate);
        final encoded = _encodeMonoWav(resampled, tier.rate, tier.bits);
        best = encoded;
        if (encoded.length <= maxSizeBytes) break;
      }

      if (best == null) return null;
      return (bytes: best, durationSeconds: durationSec);
    } catch (_) {
      return null;
    }
  }

  static Float32List _resampleMonoLinear(
    Float32List input,
    int srcRate,
    int dstRate,
  ) {
    if (srcRate == dstRate || input.isEmpty) return input;
    final double ratio = srcRate / dstRate;
    final int outLen = math.max(1, (input.length / ratio).floor());
    final out = Float32List(outLen);
    for (int i = 0; i < outLen; i++) {
      final double pos = i * ratio;
      final int idx = pos.floor();
      final double frac = pos - idx;
      final double s0 = input[idx.clamp(0, input.length - 1)];
      final double s1 = input[(idx + 1).clamp(0, input.length - 1)];
      out[i] = s0 + (s1 - s0) * frac;
    }
    return out;
  }

  static Uint8List _encodeMonoWav(
    Float32List samples,
    int sampleRate,
    int bitsPerSample,
  ) {
    final int bytesPerSample = bitsPerSample ~/ 8;
    final int dataSize = samples.length * bytesPerSample;
    final buffer = ByteData(44 + dataSize);

    void writeAscii(int offset, String s) {
      for (int i = 0; i < s.length; i++) {
        buffer.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    buffer.setUint32(4, 36 + dataSize, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    buffer.setUint32(16, 16, Endian.little);
    buffer.setUint16(20, 1, Endian.little);
    buffer.setUint16(22, 1, Endian.little);
    buffer.setUint32(24, sampleRate, Endian.little);
    buffer.setUint32(28, sampleRate * bytesPerSample, Endian.little);
    buffer.setUint16(32, bytesPerSample, Endian.little);
    buffer.setUint16(34, bitsPerSample, Endian.little);
    writeAscii(36, 'data');
    buffer.setUint32(40, dataSize, Endian.little);

    int offset = 44;
    if (bitsPerSample == 16) {
      for (int i = 0; i < samples.length; i++) {
        final pcm = (samples[i].clamp(-1.0, 1.0) * 32767.0)
            .round()
            .clamp(-32768, 32767);
        buffer.setInt16(offset, pcm, Endian.little);
        offset += 2;
      }
    } else {
      for (int i = 0; i < samples.length; i++) {
        final pcm = ((samples[i].clamp(-1.0, 1.0) * 127.0) + 128.0)
            .round()
            .clamp(0, 255);
        buffer.setUint8(offset, pcm);
        offset += 1;
      }
    }
    return buffer.buffer.asUint8List();
  }
}

class _AudioCompressionParams {
  const _AudioCompressionParams({
    required this.rawBytes,
    required this.filename,
    required this.mimeType,
    required this.maxSizeBytes,
    this.skipHeavyWavResample = false,
  });

  final Uint8List rawBytes;
  final String filename;
  final String mimeType;
  final int maxSizeBytes;
  final bool skipHeavyWavResample;
}

class _AudioOptimizationResult {
  const _AudioOptimizationResult({
    required this.bytes,
    required this.filename,
    required this.mimeType,
    this.durationSeconds,
    this.coverArtBytes,
    this.coverArtMimeType,
    this.detectedTitle,
    this.detectedArtist,
  });

  final Uint8List bytes;
  final String filename;
  final String mimeType;
  final int? durationSeconds;
  final Uint8List? coverArtBytes;
  final String? coverArtMimeType;
  final String? detectedTitle;
  final String? detectedArtist;
}

class _CompressionParams {
  const _CompressionParams({
    required this.rawBytes,
    required this.maxSizeBytes,
    required this.maxDimension,
  });

  final Uint8List rawBytes;
  final int maxSizeBytes;
  final int maxDimension;
}

class _PlatformDecodeRequired implements Exception {
  const _PlatformDecodeRequired();
}
