import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

class BrowserAudioCompressionResult {
  const BrowserAudioCompressionResult({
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

/// Decodes audio via Web Audio API and downmixes/downsamples oversized or
/// uncompressed tracks into a compact mono PCM WAV under [maxBytes] (only
/// replacing the original when it genuinely reduces size).
Future<BrowserAudioCompressionResult?> compressAudioInBrowser(
  Uint8List bytes,
  String filename,
  int maxBytes,
) async {
  web.AudioContext? ctx;
  try {
    ctx = web.AudioContext();
    final copy = Uint8List.fromList(bytes);
    final decoded = await ctx.decodeAudioData(copy.buffer.toJS).toDart;
    final int durationSec = decoded.duration.isFinite && decoded.duration > 0
        ? decoded.duration.round()
        : 0;

    // If the file is already a compressed format (mp3/m4a/ogg/webm/aac) and
    // within budget, keep original bytes while still returning accurate duration.
    final lower = filename.toLowerCase();
    final bool alreadyCompressed =
        lower.endsWith('.mp3') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.ogg') ||
        lower.endsWith('.webm');
    if (alreadyCompressed && bytes.length <= maxBytes) {
      return BrowserAudioCompressionResult(
        bytes: bytes,
        filename: filename,
        mimeType: _mimeForExt(lower),
        durationSeconds: durationSec > 0 ? durationSec : null,
      );
    }

    // Mix down to mono Float32 samples
    final int numChannels = math.max(1, decoded.numberOfChannels);
    final int srcRate = math.max(8000, decoded.sampleRate.round());
    final int srcLen = decoded.length;
    if (srcLen <= 0) return null;

    final mono = Float32List(srcLen);
    for (int ch = 0; ch < numChannels; ch++) {
      final channelData = decoded.getChannelData(ch).toDart;
      final len = math.min(srcLen, channelData.length);
      for (int i = 0; i < len; i++) {
        mono[i] += channelData[i] / numChannels;
      }
    }

    // Try progressive target rates & bit depths until under budget
    final tiers = <({int rate, int bits})>[
      (rate: math.min(srcRate, 22050), bits: 16),
      (rate: math.min(srcRate, 16000), bits: 16),
      (rate: math.min(srcRate, 11025), bits: 8),
    ];

    Uint8List? best;
    for (final tier in tiers) {
      final resampled = _resampleLinear(mono, srcRate, tier.rate);
      final encoded = _encodeMonoWav(resampled, tier.rate, tier.bits);
      best = encoded;
      if (encoded.length <= maxBytes) {
        break;
      }
    }
    if (best == null || best.length >= bytes.length) {
      return BrowserAudioCompressionResult(
        bytes: bytes,
        filename: filename,
        mimeType: _mimeForExt(lower),
        durationSeconds: durationSec > 0 ? durationSec : null,
      );
    }
    final dot = filename.lastIndexOf('.');
    final base = dot > 0 ? filename.substring(0, dot) : filename;
    return BrowserAudioCompressionResult(
      bytes: best,
      filename: '$base.wav',
      mimeType: 'audio/wav',
      durationSeconds: durationSec > 0 ? durationSec : null,
    );
  } catch (_) {
    return null;
  } finally {
    try {
      await ctx?.close().toDart;
    } catch (_) {}
  }
}

Float32List _resampleLinear(Float32List input, int srcRate, int dstRate) {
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

Uint8List _encodeMonoWav(Float32List samples, int sampleRate, int bitsPerSample) {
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
  buffer.setUint16(20, 1, Endian.little); // PCM
  buffer.setUint16(22, 1, Endian.little); // Mono
  buffer.setUint32(24, sampleRate, Endian.little);
  buffer.setUint32(28, sampleRate * bytesPerSample, Endian.little);
  buffer.setUint16(32, bytesPerSample, Endian.little);
  buffer.setUint16(34, bitsPerSample, Endian.little);
  writeAscii(36, 'data');
  buffer.setUint32(40, dataSize, Endian.little);

  int offset = 44;
  if (bitsPerSample == 16) {
    for (int i = 0; i < samples.length; i++) {
      final clamped = samples[i].clamp(-1.0, 1.0);
      final pcm = (clamped * 32767.0).round().clamp(-32768, 32767);
      buffer.setInt16(offset, pcm, Endian.little);
      offset += 2;
    }
  } else {
    for (int i = 0; i < samples.length; i++) {
      final clamped = samples[i].clamp(-1.0, 1.0);
      final pcm = ((clamped * 127.0) + 128.0).round().clamp(0, 255);
      buffer.setUint8(offset, pcm);
      offset += 1;
    }
  }
  return buffer.buffer.asUint8List();
}

String _mimeForExt(String lower) {
  if (lower.endsWith('.mp3')) return 'audio/mpeg';
  if (lower.endsWith('.m4a') || lower.endsWith('.mp4')) return 'audio/mp4';
  if (lower.endsWith('.aac')) return 'audio/aac';
  if (lower.endsWith('.ogg')) return 'audio/ogg';
  if (lower.endsWith('.webm')) return 'audio/webm';
  if (lower.endsWith('.flac')) return 'audio/flac';
  return 'audio/wav';
}
