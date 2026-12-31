import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart' show CancelToken;

@JS('fetch')
external JSPromise<_Response> _fetch(JSString url, _Init init);

extension type _Init._(JSObject _) implements JSObject {
  external factory _Init({
    String method,
    JSObject headers,
    String mode,
    String credentials,
    String cache,
    String redirect,
    String referrerPolicy,
    JSObject signal,
  });
}

@JS('AbortController')
extension type _AbortController._(JSObject _) implements JSObject {
  external factory _AbortController();
  external JSObject get signal;
  external void abort();
}

@JS('Headers')
extension type _Headers._(JSObject _) implements JSObject {
  external factory _Headers();
  external void set(String name, String value);
  external void forEach(JSFunction callback);
}

extension type _Response._(JSObject _) implements JSObject {
  external int get status;
  external _Headers get headers;
  external _Body? get body;
}

extension type _Body._(JSObject _) implements JSObject {
  external _Reader getReader();
}

extension type _Reader._(JSObject _) implements JSObject {
  external JSPromise<_Chunk> read();
  external JSPromise<JSAny?> cancel();
}

extension type _Chunk._(JSObject _) implements JSObject {
  external bool get done;
  external JSUint8Array? get value;
}

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts);
  external _Packed stream();
}

extension type _Packed._(JSObject _) implements JSObject {
  external _Body pipeThrough(_Unpacker unpacker);
}

@JS('DecompressionStream')
extension type _Unpacker._(JSObject _) implements JSObject {
  external factory _Unpacker(String format);
}

/// Everything [reader] gives, or null when that is more than [maxBytes].
Future<Uint8List?> _readAll(_Reader reader, int maxBytes) async {
  final out = BytesBuilder(copy: false);
  while (true) {
    final chunk = await reader.read().toDart;
    final value = chunk.value;
    if (chunk.done || value == null) {
      return out.takeBytes();
    }
    final bytes = value.toDart;
    if (out.length + bytes.length > maxBytes) {
      return null;
    }
    out.add(bytes);
  }
}

/// Unpacks gzip data with the unpacker of the browser; null when it is broken, gives more than [maxBytes] or the browser has
/// no unpacker.
Future<Uint8List?> webGunzip(Uint8List packed, {required int maxBytes}) async {
  _Reader? reader;
  var completed = false;
  try {
    reader = _Blob(<JSAny>[packed.toJS].toJS).stream().pipeThrough(_Unpacker('gzip')).getReader();
    final out = await _readAll(reader, maxBytes);
    completed = out != null;
    return out;
  } on Object {
    return null;
  } finally {
    if (!completed && reader != null) {
      try {
        await reader.cancel().toDart;
      } on Object {
        // stream already closed or errored
      }
    }
  }
}

/// The answer of [webFetch]: status, header names in lower case, the unpacked body.
typedef WebAnswer = ({int status, Map<String, String> headers, Uint8List body});

/// One browser fetch without cookies or referrer. Null when it fails, takes longer than [timeoutMs], is called off by
/// [cancel] or gives more than [maxBytes]. A redirect counts as a failure, but a [sameOrigin] file may be redirected within
/// the site of the page. [cache] is the fetch cache mode: with `no-cache` the browser asks the server whether its copy still
/// counts and unpacks an unchanged one from its own cache.
Future<WebAnswer?> webFetch(
  String url, {
  String method = 'GET',
  Map<String, String> headers = const <String, String>{},
  required int maxBytes,
  int timeoutMs = 15000,
  String cache = 'no-cache',
  CancelToken? cancel,
  bool sameOrigin = false,
  String? mode,
  String? credentials,
  String? redirect,
  String referrerPolicy = 'no-referrer',
}) async {
  if (cancel?.isCancelled ?? false) {
    return null;
  }
  final abort = _AbortController();
  // a member of a JS object has no tear-off
  void stop() => abort.abort();
  final timer = Timer(Duration(milliseconds: timeoutMs), stop);
  final unregister = cancel?.onCancel(stop);
  try {
    final h = _Headers();
    for (final e in headers.entries) {
      h.set(e.key, e.value);
    }
    final r = await _fetch(
      url.toJS,
      _Init(
        method: method,
        headers: h,
        mode: mode ?? (sameOrigin ? 'same-origin' : 'cors'),
        credentials: credentials ?? 'omit',
        cache: cache,
        redirect: redirect ?? (sameOrigin ? 'follow' : 'error'),
        referrerPolicy: referrerPolicy,
        signal: abort.signal,
      ),
    ).toDart;
    final names = <String, String>{};
    r.headers.forEach(
      ((JSString value, JSString name) {
        names[name.toDart.toLowerCase()] = value.toDart;
      }).toJS,
    );
    final reader = r.body?.getReader();
    final body = reader == null ? Uint8List(0) : await _readAll(reader, maxBytes);
    if (body == null) {
      stop();
      return null;
    }
    return (status: r.status, headers: names, body: body);
  } on Object {
    // no network, refused by CORS, aborted
    return null;
  } finally {
    timer.cancel();
    unregister?.call();
  }
}

final RegExp _safeAssetPathRx = RegExp(r'^[A-Za-z0-9._/\-]+$');

/// A file of the site's `web_assets/` folder; null when it cannot be had.
Future<Uint8List?> fetchAsset(
  String name, {
  int maxBytes = 32 * 1024 * 1024,
  String cache = 'default',
  int timeoutMs = 60000,
}) async {
  if (name.isEmpty ||
      name.startsWith('/') ||
      name.contains('..') ||
      name.contains('//') ||
      name.contains('?') ||
      name.contains('#') ||
      name.contains('\\') ||
      !_safeAssetPathRx.hasMatch(name)) {
    return null;
  }
  final a = await webFetch('web_assets/$name', maxBytes: maxBytes, timeoutMs: timeoutMs, cache: cache, sameOrigin: true);
  return a == null || a.status != 200 || a.body.isEmpty ? null : a.body;
}
