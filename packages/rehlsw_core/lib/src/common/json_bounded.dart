import 'dart:convert';

/// JSON of foreign data: size and nesting checked before decoding; null when over a bound or broken.
Object? boundedJson(String text, {int maxChars = 1 << 20, int maxDepth = 32}) {
  if (text.length > maxChars) return null;
  var depth = 0;
  var inStr = false;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (inStr) {
      if (c == 0x5C) {
        i++;
      } else if (c == 0x22) {
        inStr = false;
      }
      continue;
    }
    if (c == 0x22) {
      inStr = true;
    } else if (c == 0x7B || c == 0x5B) {
      if (++depth > maxDepth) return null;
    } else if (c == 0x7D || c == 0x5D) {
      depth--;
    }
  }
  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}

/// [boundedJson] of UTF-8 bytes (broken bytes read as U+FFFD), parsed straight from the bytes without a text copy; [reviver]
/// as in [JsonDecoder] (big files turn each part into its object while parsing, so the maps never live all at once).
/// The depth scan reads bytes: quotes, backslashes and brackets are ASCII and never part of a multi-byte sequence.
Object? boundedJsonBytes(List<int> bytes, {int maxBytes = 1 << 20, int maxDepth = 32, Object? Function(Object? key, Object? value)? reviver}) {
  if (bytes.length > maxBytes) return null;
  var depth = 0;
  var inStr = false;
  for (var i = 0; i < bytes.length; i++) {
    final c = bytes[i];
    if (inStr) {
      if (c == 0x5C) {
        i++;
      } else if (c == 0x22) {
        inStr = false;
      }
      continue;
    }
    if (c == 0x22) {
      inStr = true;
    } else if (c == 0x7B || c == 0x5B) {
      if (++depth > maxDepth) return null;
    } else if (c == 0x7D || c == 0x5D) {
      depth--;
    }
  }
  try {
    return const Utf8Decoder(allowMalformed: true).fuse(JsonDecoder(reviver)).convert(bytes);
  } on FormatException {
    return null;
  }
}
