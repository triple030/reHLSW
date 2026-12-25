import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'start_windows.dart';

/// 13 S43e: what a request of a second start opens (16 X81): show and front as a tray click, open NAME that and NAME;
/// a link and quit are handled apart.
List<String> ipcOpens(plat.IpcCommand c, String lastWindow) {
  if (c.kind != plat.IpcKind.show && c.kind != plat.IpcKind.front && c.kind != plat.IpcKind.open) {
    return const <String>[];
  }
  final all = trayClickOpens(lastWindow);
  final named = c.kind == plat.IpcKind.open ? const {'Games': 'games', 'Settings': 'settings'}[c.window] : null;
  return [...all, if (named != null && !all.contains(named)) named];
}
