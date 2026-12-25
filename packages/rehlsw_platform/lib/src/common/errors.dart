/// Foreign data that is refused: the list, index or answer is not used (the message is for the user).
class DataError implements Exception {
  DataError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A list fetch error that is no list format error (network, answer code, redirect).
class LookError implements Exception {
  LookError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A file step that failed. [retry]: in use or access denied (a virus scanner holds a fresh file), worth another try.
class FsError implements Exception {
  FsError(this.message, {this.retry = false});
  final String message;
  final bool retry;
  @override
  String toString() => message;
}
