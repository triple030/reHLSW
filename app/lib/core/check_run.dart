import 'dart:io' show SocketException;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'desktop.dart';
import 'game_actions.dart';
import 'join.dart';
import 'start_check.dart';

/// The note of a step a check run leaves out.
const String checkRunNote = 'Not in a check run.';

/// A check run (16 X100): a start with `--shot=`, `--perf=` or `--offscreen`. It takes no input and cannot reach the
/// world by itself: every real part the program would use goes through one of the methods here, which hands back a
/// part that starts nothing, opens nothing and stays on the loopback. A normal run gets the real part unchanged.
class CheckRun {
  const CheckRun({this.on = false, this.liveNet = false, this.startLog, this.out});

  /// From the start arguments. `--live-net` counts only in a check run (a normal run has the real network anyway).
  factory CheckRun.of(List<String> args) {
    String? arg(String name) => args.where((a) => a.startsWith('--$name=')).map((a) => a.substring(name.length + 3)).firstOrNull;
    final shot = arg('shot'), perf = arg('perf');
    final on = shot != null || perf != null || args.contains('--offscreen');
    if (!on) {
      return const CheckRun();
    }
    final log = arg('start-log');
    return CheckRun(
      on: true,
      liveNet: args.contains('--live-net'),
      startLog: log == null || log.isEmpty ? null : log,
      out: shot != null && shot.isNotEmpty ? shot : arg('perf-log'),
    );
  }

  /// The run of this process; set once at the start, before any part is built.
  static CheckRun current = const CheckRun();

  final bool on;

  /// `--live-net`: the real network, for the tools that measure it.
  final bool liveNet;

  /// `--start-log=FILE`: the starts go there, and a program inside the folder of FILE may start (the recorder).
  final String? startLog;

  /// The picture or the measure log of the run: the starts go into `OUT.starts.jsonl` beside it.
  final String? out;

  /// The network is the loopback only.
  bool get offline => on && !liveNet;

  /// Where the starts are recorded; null: nowhere (nothing starts all the same).
  String? get startsFile => startLog ?? (out == null || out!.isEmpty ? null : '$out.starts.jsonl');

  /// The launcher: records, opens no link, starts a program only inside the folder of `--start-log`.
  PidLauncher launcher(PidLauncher real) => on ? CheckLauncher(real, startsFile, startsInside: startLog != null) : real;

  /// The network of queries, list passes, masters, DNS and their HTTP.
  Network network(Network real) => offline ? LoopbackNetwork(real) : real;

  /// HTTP of downloads and release looks.
  DownloadTransport downloads(DownloadTransport real) => offline ? const _NoDownloads() : real;

  /// HTTP of update checks: a request to the loopback goes through [real].
  plat.HttpTransport http(plat.HttpTransport real) => offline ? _LoopbackHttp(real) : real;

  /// Pinned HTTP transports: null lets the real ones be made (never in a check run).
  plat.HttpTransport? backendHttp(plat.HttpTransport? given) => offline ? _LoopbackHttp(given) : given;

  /// File dialogs, Explorer, the browser, the link registration.
  DesktopPlatform desktop(DesktopPlatform real) => on ? CheckDesktop(real) : real;

  /// Explorer and the desktop shortcut of the game menus.
  GameActionSys actions(GameActionSys real) => on
      ? GameActionSys(isDir: real.isDir, exists: real.exists, write: (_, _) {}, start: (_, _) async {}, desktop: real.desktop, idList: real.idList)
      : real;

  /// The restart of the program after an update or a roll back.
  Future<void> Function(String exe, List<String> args) restart(Future<void> Function(String exe, List<String> args) real) =>
      on ? (_, _) async {} : real;

  /// An installer or a runtime setup started through the shell.
  Future<String?> Function(String exe, String args, int waitMs, {Future<void>? cancel}) shellStart(
    Future<String?> Function(String exe, String args, int waitMs, {Future<void>? cancel}) real,
  ) => on ? (_, _, _, {cancel}) async => checkRunNote : real;

  /// The live log socket of rcon: only for a server on the loopback.
  Future<T?> Function(String serverIp) logSocket<T>(Future<T?> Function(String serverIp) real) =>
      offline ? (ip) async => LoopbackNetwork.isLoopback(ip) ? real(ip) : null : real;
}

class _NoDownloads implements DownloadTransport {
  const _NoDownloads();
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async => null;
}

class _LoopbackHttp implements plat.HttpTransport {
  _LoopbackHttp(this.real);
  final plat.HttpTransport? real;

  /// A request held back fails as a connection that was not made.
  @override
  Future<plat.HttpAns> send(plat.HttpReq req, {required Duration timeout}) async {
    final r = real;
    if (r == null || !LoopbackNetwork.isLoopback(req.url.host)) {
      throw const SocketException(checkRunNote);
    }
    return r.send(req, timeout: timeout);
  }

  @override
  void close() => real?.close();
}

/// The desktop of a check run: what only reads stays (fonts, free space, the desktop folder, running programs);
/// file dialogs answer as cancelled; Explorer, the browser and the link registration do nothing.
class CheckDesktop extends DesktopPlatform {
  const CheckDesktop(this.real);
  final DesktopPlatform real;

  @override
  bool get isWindows => real.isWindows;
  @override
  bool get isLinux => real.isLinux;
  @override
  bool reduceMotion() => real.reduceMotion();
  @override
  String get folderOpener => real.folderOpener;
  @override
  Future<bool> registerDeepLink(String exePath) async => false;
  @override
  Future<bool> unregisterDeepLink(String exePath) async => false;
  @override
  Future<String?> pickExe(String title) async => null;
  @override
  Future<String?> pickGameFile(String title) async => null;
  @override
  Future<String?> pickOpenFile(String title, {String folder = '', String? filter}) async => null;
  @override
  Future<String?> pickSaveFile(String title, {String folder = '', String defaultName = ''}) async => null;
  @override
  Future<String?> pickImage(String title) async => null;
  @override
  Future<String?> pickFolder(String title) async => null;
  @override
  int? freeBytes(String path) => real.freeBytes(path);
  @override
  String? desktopDir() => real.desktopDir();
  @override
  List<int>? itemIdList(String path) => real.itemIdList(path);
  @override
  void openFolder(String path) {}
  @override
  void revealFile(String filePath) {}
  @override
  void openHttpsUrl(String url) {}
  @override
  JobObject? jobFor(int pid) => null;
  @override
  Set<String> runningNames() => real.runningNames();
  @override
  bool? isSteamAppRunning(int appId, {String exePath = '', String modFolder = ''}) =>
      real.isSteamAppRunning(appId, exePath: exePath, modFolder: modFolder);
  @override
  Future<List<String>> fontFamilies() => real.fontFamilies();
}
