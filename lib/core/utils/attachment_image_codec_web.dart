import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

bool _looksLikeGif(Uint8List b) =>
    b.length >= 6 &&
    b[0] == 0x47 &&
    b[1] == 0x49 &&
    b[2] == 0x46 &&
    b[3] == 0x38;

bool _looksLikeAnimatedWebp(Uint8List b) {
  if (b.length < 30) return false;
  if (b[0] != 0x52 ||
      b[1] != 0x49 ||
      b[2] != 0x46 ||
      b[3] != 0x46 ||
      b[8] != 0x57 ||
      b[9] != 0x45 ||
      b[10] != 0x42 ||
      b[11] != 0x50) {
    return false;
  }
  // VP8X extended WebP header sets bit 1 (0x02) of byte 20 for animation.
  if (b[12] == 0x56 &&
      b[13] == 0x50 &&
      b[14] == 0x38 &&
      b[15] == 0x58) {
    return (b[20] & 0x02) != 0;
  }
  return false;
}

/// Uses the browser's native off-main-thread image decoder & canvas encoder for
/// still images so uploading/attaching photos never freezes the UI thread.
Future<Uint8List?> compressStaticImage(
  Uint8List bytes,
  int maxDimension,
  int maxBytes,
) async {
  // Animated formats use the frame-aware path in the compression service.
  if (_looksLikeGif(bytes) || _looksLikeAnimatedWebp(bytes)) return null;

  await Future<void>.delayed(Duration.zero);
  web.ImageBitmap? bitmap;
  try {
    bitmap = await web.window
        .createImageBitmap(web.Blob(<JSAny>[bytes.toJS].toJS))
        .toDart;
    final canvas = web.HTMLCanvasElement();
    final context = canvas.getContext('2d')! as web.CanvasRenderingContext2D;
    var dimension = math.min(
      maxDimension,
      math.max(bitmap.width, bitmap.height),
    );
    var quality = 0.8;
    while (true) {
      final scale = dimension / math.max(bitmap.width, bitmap.height);
      canvas.width = math.max(1, (bitmap.width * scale).round());
      canvas.height = math.max(1, (bitmap.height * scale).round());
      context.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      final completer = Completer<web.Blob?>();
      canvas.toBlob(
        ((web.Blob? blob) => completer.complete(blob)).toJS,
        'image/webp',
        quality.toJS,
      );
      final blob = await completer.future;
      // Browsers without a WebP encoder return PNG.
      if (blob == null || blob.type != 'image/webp') return null;
      if (blob.size <= maxBytes) {
        return (await blob.arrayBuffer().toDart).toDart.asUint8List();
      }
      if (dimension <= 1) return null;
      dimension = math.max(1, (dimension * 0.75).floor());
      quality = math.max(0.35, quality - 0.1);
      // Yield a frame between retry passes so loading indicators animate cleanly.
      await Future<void>.delayed(Duration.zero);
    }
  } catch (_) {
    return null;
  } finally {
    bitmap?.close();
  }
}
