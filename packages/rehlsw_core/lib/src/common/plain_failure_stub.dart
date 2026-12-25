/// A caught failure as one plain line for a shown note or log (16 X101): the system's reason, never an exception
/// class name. The full text belongs in errors.log (`BoundLog.sink`). Without dart:io: the web, and the part both share.
library;

import 'dart:async' show TimeoutException;

import 'bound_log.dart';

final RegExp _classPrefix = RegExp(r'^\s*[A-Za-z0-9_]*(?:Exception|Error)\s*:\s*');

/// [text] without a leading exception class name.
String withoutClassName(String text) => text.replaceFirst(_classPrefix, '');

/// [withPath] is for the file errors of the desktop; no error here names a file.
String plainFailure(Object e, {bool withPath = true}) {
  if (e is TimeoutException) {
    return 'The server did not answer in time.';
  }
  if (e is StateError) {
    return e.message;
  }
  final t = withoutClassName('$e'.split('\n').first).trim();
  return t.isEmpty ? 'An unexpected error.' : t;
}

/// True when [e] is a local filesystem error: never on the web.
bool isFileSystemFailure(Object e) => false;

/// True when [e] is a network or transport unavailability error: a timeout is all the web tells.
bool isNetworkUnavailableFailure(Object e) => e is TimeoutException;

/// Writes [e] to errors.log with its [what].
void logFailure(String what, Object e) {
  try {
    BoundLog.sink?.call('$what: $e');
  } on Object {
    // a log that cannot be written never hides the note
  }
}
