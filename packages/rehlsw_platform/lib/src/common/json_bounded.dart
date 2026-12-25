import 'dart:convert';

import 'errors.dart';

/// Nesting depth of a JSON text (objects and arrays), counted without decoding; strings skipped.
int jsonDepth(String text) {
  var depth = 0, max = 0;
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
      if (++depth > max) max = depth;
    } else if (c == 0x7D || c == 0x5D) {
      depth--;
    }
  }
  return max;
}

/// Decodes JSON of foreign data with a depth bound; [DataError] with [message] when broken or too deep.
Object? jsonOrThrow(String text, {required int maxDepth, required String message}) {
  if (jsonDepth(text) > maxDepth) throw DataError(message);
  try {
    return jsonDecode(text);
  } on FormatException {
    throw DataError(message);
  }
}

/// UTF-8 text of foreign bytes: broken sequences become U+FFFD, never an exception.
String utf8Lenient(List<int> b) => utf8.decode(b, allowMalformed: true);

/// A 32 bit integer from a JSON number (no fraction), else null.
int? jsonInt32(Object? v) => v is int && v >= -2147483648 && v <= 2147483647 ? v : null;

/// A 64 bit integer from a JSON number (no fraction), else null.
int? jsonInt64(Object? v) => v is int ? v : null;
