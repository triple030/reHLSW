/// [plainFailure] and its kin: the desktop version knows the errors of dart:io, the web has none of them.
library;

export 'plain_failure_stub.dart'
    if (dart.library.io) 'plain_failure_io.dart'
    show isFileSystemFailure, isNetworkUnavailableFailure, logFailure, plainFailure;
