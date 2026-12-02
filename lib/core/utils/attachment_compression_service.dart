import 'dart:math' as math;
import 'dart:ui' as ui;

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
    final bool appearsToBeImage =
        isImageFileName(filename) || isImageMime(mimeType);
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

    // 1. Try pure-Dart isolate-friendly optimization first (WAV PCM & MP3 tags).
    final _AudioOptimizationResult pureResult = await compute(
      _optimizeAudioInIsolate,
      _AudioCompressionParams(
        rawBytes: bytes,
        filename: filename,
        mimeType: fallbackMime,
        maxSizeBytes: maxSizeBytes,
      ),
    );

    Uint8List bestBytes = pureResult.bytes;
    String bestFilename = pureResult.filename;
    String bestMime = pureResult.mimeType;
    int? durationSeconds = pureResult.durationSeconds;

    // 2. On Web, optionally leverage Web Audio API for additional savings or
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
    );
  }

  static _AudioOptimizationResult _optimizeAudioInIsolate(
    _AudioCompressionParams params,
  ) {
    final bytes = params.rawBytes;
    final lower = params.filename.toLowerCase().trim();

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
    if (isWav) {
      final wavOut = _compressWavPcm(bytes, params.maxSizeBytes);
      if (wavOut != null) {
        final dot = params.filename.lastIndexOf('.');
        final base = dot > 0 ? params.filename.substring(0, dot) : params.filename;
        return _AudioOptimizationResult(
          bytes: wavOut.bytes.length < bytes.length ? wavOut.bytes : bytes,
          filename: '$base.wav',
          mimeType: 'audio/wav',
          durationSeconds: wavOut.durationSeconds,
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
        );
      }
    }

    return _AudioOptimizationResult(
      bytes: bytes,
      filename: params.filename,
      mimeType: params.mimeType,
      durationSeconds: null,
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
  });

  final Uint8List rawBytes;
  final String filename;
  final String mimeType;
  final int maxSizeBytes;
}

class _AudioOptimizationResult {
  const _AudioOptimizationResult({
    required this.bytes,
    required this.filename,
    required this.mimeType,
    this.durationSeconds,
  });

  final Uint8List bytes;
  final String filename;
  final String mimeType;
  final int? durationSeconds;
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
