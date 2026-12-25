/// A caught failure as one plain line for a shown note or log (16 X101): the system's reason, never an exception
/// class name. The full text belongs in errors.log (`BoundLog.sink`). With the errors of dart:io.
library;

import 'dart:async' show TimeoutException;
import 'dart:io' show FileSystemException, HttpException, SocketException, TlsException;

import 'plain_failure_stub.dart' as pure;

export 'plain_failure_stub.dart' show logFailure;

/// [withPath] false leaves the file path out where the note names the file itself.
String plainFailure(Object e, {bool withPath = true}) {
  if (e is FileSystemException) {
    final why = (e.osError?.message ?? e.message).trim();
    final op = e.message.toLowerCase();
    final verb = op.contains('read') || op.contains('open') ? 'read' : (op.contains('delet') ? 'delete' : 'write');
    return !withPath || e.path == null || e.path!.isEmpty ? why : 'Could not $verb ${e.path}: $why';
  }
  if (e is SocketException) {
    final why = (e.osError?.message ?? e.message).trim();
    return why.isEmpty ? 'The server could not be reached.' : why;
  }
  if (e is TlsException) {
    return 'The secure connection failed.';
  }
  if (e is HttpException) {
    return pure.withoutClassName(e.message);
  }
  return pure.plainFailure(e);
}

/// True when [e] is a local filesystem error (never eligible for remote fallback).
bool isFileSystemFailure(Object e) => e is FileSystemException;

/// True when [e] is a network or transport unavailability error (DNS, TCP, HTTP, or timeout).
bool isNetworkUnavailableFailure(Object e) => e is TimeoutException || e is SocketException || e is HttpException;
