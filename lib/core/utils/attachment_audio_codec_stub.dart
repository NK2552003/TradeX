import 'dart:typed_data';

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

Future<BrowserAudioCompressionResult?> compressAudioInBrowser(
  Uint8List bytes,
  String filename,
  int maxBytes,
) async => null;
