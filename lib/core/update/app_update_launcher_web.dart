import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('globalThis.alphajournalUpdate')
external JSObject? get _updateBridge;

@JS('globalThis.alphajournalUpdate.reload')
external JSPromise<JSBoolean> _reload();

@JS('globalThis.alphajournalUpdate.reloadOnceForChunk')
external JSPromise<JSBoolean> _reloadOnceForChunk(JSString prefix);

Future<bool> installAppUpdate(Uri? updateUri) async {
  final bridge = _updateBridge;
  if (bridge == null || !bridge.has('reload')) return false;
  try {
    return (await _reload().toDart).toDart;
  } on Object {
    return false;
  }
}

Future<bool> reloadOnceForDeferredChunk() async {
  final bridge = _updateBridge;
  if (bridge == null || !bridge.has('reloadOnceForChunk')) return false;
  try {
    return (await _reloadOnceForChunk('aj_chunk_reload_v1'.toJS).toDart).toDart;
  } on Object {
    return false;
  }
}
