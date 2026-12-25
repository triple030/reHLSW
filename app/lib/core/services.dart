import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:rehlsw_core/io.dart' show WinInstallerTrust;
import 'package:rehlsw_core/rehlsw_core.dart' show Catalog;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'check_run.dart';
import 'env.dart' show appVersion;
import 'linux_runner.dart' show linuxChildProcessEnv;

/// Optional Authenticode publisher CN compiled into signed releases via release.json (`REHLSW_CERT_PUBLISHER`).
const String releaseCertPublisher = String.fromEnvironment('REHLSW_CERT_PUBLISHER');

/// Wires GitHub-hosted updates for one app run.
/// Steam server lists and the shared fake-server blocklist come from `master.rehlsw.workers.dev`
/// by default and can both be disabled in Settings, with zero accounts, telemetry, or crash uploads.
class AppServices extends ChangeNotifier {
  AppServices({
    required this.settings,
    required this.catalog,
    required this.fs,
    required this.dataDir,
    required this.exe,
    required this.pid,
    required this.lock,
    required this.saveSoon,
    required this.gameRunning,
    required this.launch,
    required this.exitApp,
    plat.SystemInfo? system,
    plat.Clock? clock,
    plat.Timers? timers,
    plat.HttpTransport? plainTransport,
    String publicKey = plat.releasePublicKey,
    String releaseUrl = plat.releaseListUrl,
    this.onUpdateOffer,
    this.onRolledBack,
    this.onWhatsNew,
    this.log,
    plat.SetupHold? holdSetup,
    String expectedPublisher = releaseCertPublisher,
    plat.SetupPublisherCheck? verifyPublisher,
    Map<String, String>? environment,
  }) : environment = environment ?? Platform.environment,
       system = system ?? plat.SystemInfo.current,
       clock = clock ?? plat.SystemClock(),
       timers = timers ?? plat.RealTimers() {
    final ua = plat.userAgentOf(appVersion, this.system);
    _plain = plainTransport ?? CheckRun.current.http(plat.IoTransport());
    updateSource = plat.UpdateSource(
      updateUrl: settings.get('update.url'),
      releaseUrl: releaseUrl,
    );
    guard = plat.UpdateGuard(
      fs: fs,
      dataDir: dataDir,
      exe: exe,
      clock: this.clock,
      windows: this.system.os == 'windows',
    );
    updater = plat.Updater(
      source: updateSource,
      plain: _plain,
      fs: fs,
      clock: this.clock,
      program: exe,
      pid: pid,
      userAgent: ua,
      publicKey: publicKey,
      tempDir: plat.joinPath(dataDir, 'updates'),
      environment: this.environment,
    );
    startUp = plat.StartUp(
      guard: guard,
      lock: lock,
      timers: this.timers,
      current: appVersion,
      exe: exe,
      launch: launch,
      cleanUp: ({bool keepOld = false}) => updater.cleanUp(keepOld: keepOld),
      publicKey: publicKey,
      onRolledBack: onRolledBack,
      onWhatsNew: _notes,
    );
    updates = plat.UpdateService(
      updater: updater,
      guard: guard,
      clock: this.clock,
      timers: this.timers,
      current: appVersion,
      rid: ridFor(this.system),
      getSetting: settings.get,
      setSetting: _setAndSaveSoon,
      gameRunning: gameRunning,
      launch: launch,
      exit: exitApp,
      onOffer: onUpdateOffer,
      holdSetup: holdSetup ?? defaultSetupHold,
      expectedPublisher: expectedPublisher,
      verifyPublisher: verifyPublisher ?? defaultPublisherCheck,
      onError: (e) => log?.call('Update error: $e'),
    );
  }

  final plat.Settings settings;
  final Catalog catalog;
  final plat.Fs fs;
  final String dataDir, exe;
  final int pid;
  final plat.InstanceLock lock;
  final void Function() saveSoon;
  final bool Function() gameRunning;
  final plat.Launch launch;
  final void Function() exitApp;
  final plat.SystemInfo system;
  final plat.Clock clock;
  final plat.Timers timers;
  final void Function(plat.UpdateInfo info)? onUpdateOffer;
  final void Function(String version)? onRolledBack;
  final void Function(String version, List<plat.UpdateNote> notes)? onWhatsNew;

  /// Lines for errors.log; null: nowhere.
  final void Function(String line)? log;
  final Map<String, String> environment;

  late final plat.HttpTransport _plain;

  late final plat.UpdateSource updateSource;
  late final plat.UpdateGuard guard;
  late final plat.Updater updater;
  late final plat.StartUp startUp;
  late final plat.UpdateService updates;

  bool _started = false;
  bool get started => _started;

  /// U33a: notes of an update wait here (one set) until the What's New window takes them.
  (String, List<plat.UpdateNote>)? pendingNotes;
  void Function(String version, List<plat.UpdateNote> notes)? _whatsNewWindow;

  /// The What's New window (set when it can show): pending notes go to it at once.
  set whatsNewWindow(void Function(String version, List<plat.UpdateNote> notes)? show) {
    _whatsNewWindow = show;
    final p = pendingNotes;
    if (show != null && p != null) {
      pendingNotes = null;
      show(p.$1, p.$2);
    }
  }

  void _notes(String version, List<plat.UpdateNote> notes) {
    onWhatsNew?.call(version, notes);
    final w = _whatsNewWindow;
    if (w == null) {
      pendingNotes = (version, notes);
    } else {
      w(version, notes);
    }
  }

  /// 14 U28a: the start of a new version on trial failed: the old program comes back at once and this one ends.
  Future<bool> uncaught() async {
    if (!await startUp.crashed()) {
      return false;
    }
    exitApp();
    return true;
  }

  static String ridFor(plat.SystemInfo s) => s.os == 'windows' ? 'win-x64' : (s.arch == 'arm64' ? 'linux-arm64' : 'linux-x64');

  void _setAndSaveSoon(String k, String v) {
    settings.set(k, v);
    saveSoon();
  }

  /// Starts GitHub update checks.
  void start() {
    if (_started) {
      return;
    }
    _started = true;
    if (updateSource.list.isNotEmpty) {
      updates.start();
    }
  }

  /// 14 U38: Settings "Check for updates": the line to show. No source: its own line without a network call.
  Future<String> checkNow(void Function(plat.UpdateInfo info, bool badBefore) offer) async {
    if (updateSource.list.isEmpty) {
      return plat.UpdateFlow.noSource;
    }
    final r = await updates.look(manual: true);
    final info = r.info;
    if (info == null) {
      return r.message.isNotEmpty ? r.message : plat.UpdateFlow.upToDate(appVersion);
    }
    if (!updater.canReplace) {
      final why = updater.isPackageManaged
          ? updater.packageManagedMessage
          : (updater.isFolderProgram ? plat.Updater.folderProgram : plat.Updater.cannotReplace);
      return '${plat.UpdateFlow.available(info.version)} $why';
    }
    offer(info, r.badBefore);
    return plat.UpdateFlow.available(info.version);
  }

  /// Stops all scheduled timers and finishes the start guard cleanly.
  void stop() {
    updates.stop();
    startUp.cleanEnd();
    _started = false;
    _plain.close();
  }

  /// 16 X62a: holds the downloaded update installer until it starts and resolves its canonical handle path.
  static plat.HeldSetup? holdUpdateSetup(String file, String sha256) {
    final held = WinInstallerTrust().hold(file, sha256, maxBytes: 400 * 1024 * 1024);
    if (held == null || held.canonicalPath.isEmpty) {
      held?.release();
      return null;
    }
    return plat.HeldSetup(held.canonicalPath, held.release);
  }

  static plat.SetupHold? get defaultSetupHold => Platform.isWindows ? holdUpdateSetup : null;

  static String? verifyUpdatePublisher(String file, String expectedPublisher) =>
      WinInstallerTrust(allowRevocationOffline: false).check(file, expectedPublisher);

  static plat.SetupPublisherCheck? get defaultPublisherCheck => Platform.isWindows ? verifyUpdatePublisher : null;

  static Future<void> realLaunch(String exe, List<String> args) async {
    final childEnv = linuxChildProcessEnv();
    await Process.start(
      exe,
      args,
      environment: childEnv.environment,
      includeParentEnvironment: childEnv.includeParentEnvironment,
      mode: ProcessStartMode.detached,
    );
  }
}
