import '../common/fs.dart';
import 'settings_io_defaults_stub.dart' if (dart.library.io) 'settings_io_defaults_io.dart';

/// Where the program keeps its data (13 S1 to S6, S36a). Resolved once per process.
class DataFolders {
  const DataFolders(this.data, {required this.portable});

  /// The data folder (S1 to S6): usergames and shared data files live here.
  final String data;

  /// True when [data] is the folder `data` next to the program.
  final bool portable;

  /// The app's own files (settings.json): portable `data/user` (Flutter owns `data`, S36a), else the data folder itself.
  String get user => portable ? joinPath(data, 'user') : data;

  static bool _rooted(String p, {required bool windows}) =>
      p.startsWith('/') || (windows && p.startsWith(r'\')) || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(p);

  /// A protected program folder: Program Files, /usr, /opt, /bin, /sbin, /lib, /lib64, /app, /snap (S3).
  static bool protectedDir(String dir) {
    final d = '${dir.replaceAll(r'\', '/').replaceAll(RegExp(r'/+$'), '')}/';
    final lower = d.toLowerCase();
    return d.startsWith('/usr/') ||
        d.startsWith('/opt/') ||
        d.startsWith('/bin/') ||
        d.startsWith('/sbin/') ||
        d.startsWith('/lib/') ||
        d.startsWith('/lib64/') ||
        d.startsWith('/app/') ||
        d.startsWith('/snap/') ||
        lower.contains('/program files');
  }

  /// A developer run never uses a portable folder (S5): dart or the Flutter tester.
  static bool developerRun(String program) {
    final n = baseName(program).toLowerCase();
    return n == 'dart' || n == 'dart.exe' || n.startsWith('flutter_tester');
  }

  /// [dataOverride]: REHLSW_DATA (fallback LB_DATA), [program]: the program file, [profile]: Windows %APPDATA%/reHLSW, Linux ~/.config/rehlsw.
  static DataFolders resolve({
    required String? dataOverride,
    required String program,
    required String profile,
    required Fs fs,
    required int pid,
    bool? windows,
  }) {
    final isWin = windows ?? defaultIsWindows;
    final own = dataOverride ?? '';
    if (own.isNotEmpty && _rooted(own, windows: isWin)) {
      try {
        fs.mkdirs(own);
      } on Object {
        // S6a: a folder that cannot be made: the program still starts, nothing is kept
      }
      return DataFolders(own, portable: false);
    }
    final exeDir = parentOf(program);
    // S5a: an installed copy (the installer's unins000.exe beside the program) keeps its data in the profile: the
    // installer replaces the program folder
    final installed = program.isNotEmpty && fs.exists(joinPath(exeDir, 'unins000.exe'));
    final packaged = program.isNotEmpty && fs.exists(joinPath(exeDir, '.packaged'));
    if (program.isNotEmpty && !developerRun(program) && !installed && !packaged && !protectedDir(exeDir)) {
      final portable = joinPath(exeDir, 'data');
      if (fs.dirExists(portable) && fs.writable(portable, pid)) return DataFolders(portable, portable: true);
      if (!fs.dirExists(portable) && fs.writable(exeDir, pid)) {
        try {
          fs.mkdirs(portable);
          return DataFolders(portable, portable: true);
        } on Object {
          // fall back to profile if portable dir cannot be created
        }
      }
    }
    return DataFolders(profile, portable: false);
  }
}
