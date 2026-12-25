/// Platform core of reHLSW without UI: settings (13), updates (14), security bounds (16).
library;

export 'pure.dart';
export 'src/backend/backend.dart';
export 'src/common/fs_io.dart';
export 'src/common/http.dart';
export 'src/common/log.dart';
export 'src/security/ipc.dart';
export 'src/security/secrets.dart';
export 'src/updates/guard.dart';
export 'src/updates/service.dart';
export 'src/updates/startup.dart';
export 'src/updates/updater.dart';
