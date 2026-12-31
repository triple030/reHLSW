import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_platform/pure.dart' as plat;

import '../web/web_fetch.dart';

/// The shipped languages are fetched one by one when they are chosen.
const bool fetchesLanguages = true;

bool readsFileHeads(plat.Fs fs) => false;

(Uint8List, int)? readFileHead(String path, {required int max, required int head}) => null;

final RegExp _keyRx = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// Per-request timeout for web language asset fetches (ms).
const int _langFetchTimeoutMs = 10000;

/// Display names of the languages that can be fetched, by key (`web_assets/lang_index.json`).
Future<Map<String, String>> fetchLanguageNames() async {
  final b = await fetchAsset('lang_index.json', timeoutMs: _langFetchTimeoutMs);
  if (b == null) {
    return const <String, String>{};
  }
  final out = <String, String>{};
  try {
    final j = jsonDecode(utf8.decode(b, allowMalformed: true));
    if (j is Map) {
      for (final e in j.entries) {
        final k = e.key, v = e.value;
        if (k is String && v is String && _keyRx.hasMatch(k)) {
          out[k] = v;
        }
      }
    }
  } on FormatException {
    return const <String, String>{};
  }
  return out;
}

/// The text of `web_assets/lang/[key].txt`; null when it cannot be had.
Future<String?> fetchLanguage(String key) async {
  if (!_keyRx.hasMatch(key)) {
    return null;
  }
  final b = await fetchAsset('lang/$key.txt', maxBytes: plat.Languages.maxFileBytes, timeoutMs: _langFetchTimeoutMs);
  return b == null ? null : utf8.decode(b, allowMalformed: true);
}
