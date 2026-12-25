import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'file_names.dart';

@JS('window')
external _Window get _window;

@JS('document')
external _Document get _document;

extension type _Window._(JSObject _) implements JSObject {
  external JSObject? open(String url, String target, String features);
  external _Storage get localStorage;
  external void addEventListener(String type, JSFunction listener);
  external void removeEventListener(String type, JSFunction listener);
}

extension type _Document._(JSObject _) implements JSObject {
  external _Element createElement(String tag);
  external _Element get body;
}

extension type _Element._(JSObject _) implements JSObject {
  external void append(JSObject child);
  external void remove();
  external void click();
  external void setAttribute(String name, String value);
  external void addEventListener(String type, JSFunction listener);
  external void removeEventListener(String type, JSFunction listener);
}

extension type _Storage._(JSObject _) implements JSObject {
  external int get length;
  external String? key(int index);
  external String? getItem(String key);
  external void setItem(String key, String value);
  external void removeItem(String key);
}

extension type _StorageEvent._(JSObject _) implements JSObject {
  external String? get key;
  external String? get newValue;
}

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts, _BlobOptions options);
}

extension type _BlobOptions._(JSObject _) implements JSObject {
  external factory _BlobOptions({String type});
}

@JS('URL')
extension type _Url._(JSObject _) implements JSObject {
  external static String createObjectURL(JSObject blob);
  external static void revokeObjectURL(String url);
}

extension type _File._(JSObject _) implements JSObject {
  external String get name;
  external int get size;
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

/// Opens [url] in a new tab that knows nothing of this one. Returns false when blocked or rejected.
bool openTab(String url) {
  try {
    return _window.open(url, '_blank', 'noopener,noreferrer') != null;
  } on Object {
    return false;
  }
}

/// Hands [uri] (steam://, rehlsw://) to the program registered for it, as a click on a link does.
bool followLink(String uri) {
  try {
    final a = _document.createElement('a')
      ..['href'] = uri.toJS
      ..['rel'] = 'noopener noreferrer'.toJS;
    _click(a);
    return true;
  } on Object {
    return false;
  }
}

void _attach(_Element e) {
  (e['style'] as JSObject?)?['display'] = 'none'.toJS;
  _document.body.append(e);
}

void _click(_Element e) {
  _attach(e);
  e
    ..click()
    ..remove();
}

/// Leaves every key to the browser (`index.html`): a page that shows no window can be reloaded with F5.
void leaveKeysToBrowser() => _document.body.setAttribute('data-browser-keys', '');

/// Calls [flush] when the page goes away (closed, reloaded, left).
void onPageHide(void Function() flush) => _window.addEventListener('pagehide', ((JSObject _) => flush()).toJS);

/// Saves [bytes] as a download named [name].
void download(String name, Uint8List bytes, {String type = 'application/octet-stream'}) {
  final url = _Url.createObjectURL(_Blob(<JSAny>[bytes.toJS].toJS, _BlobOptions(type: type)));
  _click(
    _document.createElement('a')
      ..['href'] = url.toJS
      ..['download'] = name.toJS,
  );
  // the browser reads the address after the click returned, later still when it asks where to save
  Timer(const Duration(seconds: 60), () => _Url.revokeObjectURL(url));
}

/// Files the user chose, by the path the program knows them by (`picked/NAME`): the newest [pickedMaxFiles], at most
/// [pickedMaxBytes] together.
final Map<String, Uint8List> pickedFiles = <String, Uint8List>{};

const String pickedDir = 'picked';

const int pickedMaxFiles = 8;
const int pickedMaxBytes = 64 * 1024 * 1024;

/// Keeps [bytes] as [path] in [pickedFiles], the oldest files make room.
void keepPicked(String path, Uint8List bytes) {
  pickedFiles.remove(path);
  final sizes = <String, int>{for (final e in pickedFiles.entries) e.key: e.value.length};
  evictedFor(sizes, bytes.length, maxFiles: pickedMaxFiles, maxBytes: pickedMaxBytes).forEach(pickedFiles.remove);
  pickedFiles[path] = bytes;
}

/// The largest file [pickFile] takes, in MB.
const int pickMaxMb = 32;

/// What the window says of a larger one: a whole text, the language files know it by these words.
const String pickTooLarge = 'The file is larger than 32 MB.';

/// The chosen file is larger than [pickFile] takes.
class PickedTooLarge implements Exception {
  const PickedTooLarge();
}

/// Override for tests simulating browsers without `HTMLInputElement.oncancel`.
bool Function(JSObject input)? supportsInputCancel;

/// Fallback delay when the browser does not support `HTMLInputElement.oncancel`.
const Duration pickFocusFallback = Duration(milliseconds: 2500);

/// Asks for one file ([accept]: `.yml,.res`, '' = any) and keeps it in [pickedFiles]; its path, or null when nothing was
/// chosen or the file could not be read. Throws [PickedTooLarge].
Future<String?> pickFile({String accept = '', int maxBytes = pickMaxMb * 1024 * 1024}) {
  final done = Completer<String?>();
  final input = _document.createElement('input')
    ..['type'] = 'file'.toJS
    ..['accept'] = accept.toJS;
  final hasCancel = supportsInputCancel?.call(input) ?? input.has('oncancel');
  late final JSFunction onAnswer;
  JSFunction? onFocus;
  Timer? wait;
  var over = false;

  Future<void> take() async {
    if (over) {
      return;
    }
    over = true;
    wait?.cancel();
    input
      ..removeEventListener('change', onAnswer)
      ..removeEventListener('cancel', onAnswer)
      ..remove();
    if (onFocus != null) {
      _window.removeEventListener('focus', onFocus);
    }
    final f = (input['files'] as JSObject?)?.getProperty<_File?>(0.toJS);
    if (f == null) {
      done.complete(null);
      return;
    }
    if (f.size > maxBytes) {
      done.completeError(const PickedTooLarge());
      return;
    }
    try {
      final bytes = (await f.arrayBuffer().toDart).toDart.asUint8List();
      if (bytes.length > maxBytes) {
        done.completeError(const PickedTooLarge());
        return;
      }
      final path = '$pickedDir/${safeFileName(f.name)}';
      keepPicked(path, bytes);
      done.complete(path);
    } on Object {
      done.complete(null);
    }
  }

  onAnswer = ((JSObject _) => unawaited(take())).toJS;
  input
    ..addEventListener('change', onAnswer)
    ..addEventListener('cancel', onAnswer);
  if (!hasCancel) {
    // Fallback for browsers without `cancel`: wait long enough for slow devices to emit `change` after focus returns.
    onFocus = ((JSObject _) {
      wait?.cancel();
      wait = Timer(pickFocusFallback, () => unawaited(take()));
    }).toJS;
    _window.addEventListener('focus', onFocus);
  }
  // it stays in the page until the answer: some browsers forget the dialog of an input that was taken out
  _attach(input);
  input.click();
  return done.future;
}

/// `localStorage` below [prefix]. A browser may refuse it (blocked site data) or run full: nothing here throws.
class BrowserStorage {
  const BrowserStorage(this.prefix);

  final String prefix;

  /// Every entry; null when the browser refuses its storage.
  Map<String, String>? readAll() {
    try {
      final s = _window.localStorage;
      final out = <String, String>{};
      for (var i = 0; i < s.length; i++) {
        final k = s.key(i);
        final v = k == null || !k.startsWith(prefix) ? null : s.getItem(k);
        if (v != null) {
          out[k!.substring(prefix.length)] = v;
        }
      }
      return out;
    } on Object {
      return null;
    }
  }

  /// One entry as it stands now, whatever tab wrote it; null without one.
  String? read(String name) {
    try {
      return _window.localStorage.getItem('$prefix$name');
    } on Object {
      return null;
    }
  }

  /// False when it was not kept.
  bool write(String name, String value) {
    try {
      _window.localStorage.setItem('$prefix$name', value);
      return true;
    } on Object {
      return false;
    }
  }

  void remove(String name) {
    try {
      _window.localStorage.removeItem('$prefix$name');
    } on Object {
      // refused: nothing was kept there either
    }
  }

  /// Calls [change] for every entry another tab wrote or removed (value null); name null: that tab cleared everything.
  /// The result ends it.
  void Function() onOtherTab(void Function(String? name, String? value) change) {
    final listener = ((_StorageEvent e) {
      final key = e.key;
      if (key == null) {
        change(null, null);
      } else if (key.startsWith(prefix)) {
        change(key.substring(prefix.length), e.newValue);
      }
    }).toJS;
    _window.addEventListener('storage', listener);
    return () => _window.removeEventListener('storage', listener);
  }
}
