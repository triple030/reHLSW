import 'dart:async';

import '../common/clock.dart';
import '../common/fs.dart';
import '../common/timers.dart';
import 'flow.dart';
import 'guard.dart';
import 'startup.dart';
import 'update_list.dart';
import 'updater.dart';

/// A held update installer file: [path] is the canonical path resolved from the open handle,
/// and [release] closes the hold once verification and launch finish.
class HeldSetup {
  const HeldSetup(this.path, this.release);
  final String path;
  final void Function() release;
}

/// See [UpdateService.holdSetup].
typedef SetupHold = HeldSetup? Function(String file, String sha256);

/// Checks that the downloaded installer at [file] carries a valid Authenticode signature matching [expectedPublisher].
/// Returns null when valid, or an error reason otherwise.
typedef SetupPublisherCheck = String? Function(String file, String expectedPublisher);

/// What a look gave.
class LookResult {
  const LookResult(this.info, this.message, {this.badBefore = false, this.failed = false});

  /// The version to offer, null = none.
  final UpdateInfo? info;

  /// For the manual look: "reHLSW V is up to date.", "No update source is set." or "Could not look for updates: REASON"; '' when there is an offer.
  final String message;

  /// The offered version did not start last time (U31): the offer says so.
  final bool badBefore;

  /// True when the look failed due to a network, timeout, or manifest verification error.
  final bool failed;
}

/// The update flow of a running program (14 U37 to U41, U22): automatic look, manual look, install, restart.
class UpdateService {
  UpdateService({
    required this.updater,
    required this.guard,
    required this.clock,
    required this.timers,
    required this.current,
    required this.rid,
    required this.getSetting,
    required this.setSetting,
    required this.gameRunning,
    required this.launch,
    required this.exit,
    this.onOffer,
    this.holdSetup,
    this.expectedPublisher = '',
    this.verifyPublisher,
    this.onError,
  });

  /// The error behind a line the user reads (U38a): for errors.log.
  final void Function(Object error)? onError;

  /// Holds the downloaded installer against changes until it has started (U22b, 16 X62): given the file and the SHA-256
  /// of the signed list, it keeps the file open without write or delete sharing, reads it again and returns the release
  /// call, or null when the file is not the checked one any more. null here: no hold on this system.
  final SetupHold? holdSetup;

  /// Optional Authenticode publisher CN required on the downloaded Windows update installer.
  /// Empty until code signing is configured; when non-empty, [verifyPublisher] must pass while the file is held.
  final String expectedPublisher;

  /// Platform Authenticode verification callback invoked when [expectedPublisher] is non-empty.
  final SetupPublisherCheck? verifyPublisher;

  final Updater updater;
  final UpdateGuard guard;
  final Clock clock;
  final Timers timers;
  final String current, rid;
  final String Function(String key) getSetting;
  final void Function(String key, String value) setSetting;
  final bool Function() gameRunning;
  final Launch launch;

  /// Ends this process (after the new program was started).
  final void Function() exit;

  /// An automatic look found a version to offer (the dialog of the app).
  final void Function(UpdateInfo info)? onOffer;

  static const Duration gameRunningRetry = Duration(minutes: 5);
  static const List<Duration> startupRetryBackoff = <Duration>[
    Duration(minutes: 5),
    Duration(minutes: 30),
    Duration(hours: 2),
  ];

  bool _looking = false;
  bool _stopped = false;
  bool _startupCheck = false;
  int _startupRetries = 0;
  int _generation = 0;
  Future<void>? _inFlight;
  TimerHandle? _next;
  bool get looking => _looking;

  /// One automatic look 20 s after startup (with conditional GET when cached),
  /// then again every 24 h while the app stays open (U37).
  /// Disabled when installed via a system package manager (APT, DNF, Flatpak).
  void start() {
    _generation++;
    _stopped = false;
    _startupCheck = true;
    _startupRetries = 0;
    _next?.cancel();
    _next = null;
    if (updater.isPackageManaged) return;
    _next = timers.after(UpdateFlow.firstLook, _auto);
  }

  void stop() {
    _generation++;
    _stopped = true;
    _startupCheck = false;
    _startupRetries = 0;
    _next?.cancel();
    _next = null;
  }

  Future<void> _auto() async {
    final gen = _generation;
    if (_stopped || gen != _generation) return;
    final auto = getSetting('update.auto');
    final can = updater.canCheck;
    if (auto == '0' || !can) {
      _startupCheck = false;
      _startupRetries = 0;
      return;
    }
    if (gameRunning()) {
      _next = timers.after(gameRunningRetry, _auto);
      return;
    }
    if (_looking) {
      _next = timers.after(const Duration(minutes: 1), _auto);
      return;
    }
    final ok = UpdateFlow.autoLook(
      updateAuto: auto,
      lastCheck: getSetting('update.lastCheck'),
      now: clock.now(),
      gameRunning: false,
      canReplace: can,
      looking: _looking,
      startup: _startupCheck,
    );
    var wait = UpdateFlow.between;
    if (ok) {
      final r = await look(manual: false);
      if (_stopped || gen != _generation) return;
      if (!r.failed) {
        _startupCheck = false;
        _startupRetries = 0;
        if (r.info != null) onOffer?.call(r.info!);
      } else if (_startupCheck && _startupRetries < startupRetryBackoff.length) {
        wait = startupRetryBackoff[_startupRetries];
        _startupRetries++;
      } else {
        _startupCheck = false;
        _startupRetries = 0;
      }
    } else {
      final last = DateTime.tryParse(getSetting('update.lastCheck'));
      if (last != null) {
        final left = UpdateFlow.between - clock.now().difference(last.toUtc());
        if (left > Duration.zero && left < UpdateFlow.between) wait = left;
      }
    }
    if (!_stopped && gen == _generation && getSetting('update.auto') != '0' && updater.canCheck) {
      _next = timers.after(wait < const Duration(minutes: 1) ? const Duration(minutes: 1) : wait, _auto);
    }
  }

  /// One look at a time. Manual (Settings, "Check for updates"): waits for any in-flight look to finish,
  /// then always fetches fresh without If-None-Match, and offers a bad version with its line (U31, U38).
  Future<LookResult> look({required bool manual}) async {
    while (_inFlight != null) {
      if (!manual) return const LookResult(null, '');
      await _inFlight;
      if (_stopped) return const LookResult(null, '');
    }
    if (updater.isMsStoreManaged) return LookResult(null, manual ? updater.packageManagedMessage : '');
    if (updater.source.list.isEmpty) return LookResult(null, manual ? UpdateFlow.noSource : '');
    final done = Completer<void>();
    _inFlight = done.future;
    _looking = true;
    try {
      return await _runLook(manual: manual);
    } finally {
      _inFlight = null;
      _looking = false;
      done.complete();
    }
  }

  Future<LookResult> _runLook({required bool manual}) async {
    final gen = _generation;
    try {
      final srcUrl = updater.source.list;
      final decoded = manual
          ? ''
          : UpdateFlow.decodeEtag(
              getSetting('update.etag'),
              currentVersion: current,
              rid: rid,
              sourceUrl: srcUrl,
              now: clock.now(),
            );
      final ifNoneMatch = decoded.isEmpty ? null : decoded;
      final info = await updater.check(
        current: current,
        rid: rid,
        lastPublished: getSetting('update.published'),
        lastVersion: getSetting('update.last_version'),
        ifNoneMatch: ifNoneMatch,
        onPublished: (p) => setSetting('update.published', p),
        onVersion: (v) => setSetting('update.last_version', v),
        onLooked: (w) => setSetting('update.lastCheck', w),
        onEtag: (e, until) {
          final encoded = e.isEmpty
              ? ''
              : UpdateFlow.encodeEtag(
                  currentVersion: current,
                  rid: rid,
                  sourceUrl: srcUrl,
                  verifiedAt: clock.now(),
                  until: until,
                  rawEtag: e,
                );
          if (getSetting('update.etag') != encoded) setSetting('update.etag', encoded);
        },
      );
      if (!_stopped && gen == _generation) {
        _startupCheck = false;
        _startupRetries = 0;
      }
      if (info == null || !guard.shouldOffer(info.version, manual: manual)) {
        return LookResult(null, manual ? UpdateFlow.upToDate(current) : '');
      }
      return LookResult(info, '', badBefore: guard.isBad(info.version));
    } on Object catch (e) {
      onError?.call(e);
      return LookResult(
        null,
        manual ? UpdateFlow.lookFailed(UpdateFlow.reasonOf(e, UpdateFlow.unreachable)) : '',
        failed: true,
      );
    }
  }

  /// "Update now" (U39, U22): download, swap, guard Begin, start the new program with --restart, end this process.
  /// Returns null when the program ends, else the failure line ("Update failed: REASON").
  Future<String?> install(UpdateInfo info, {void Function(String line)? progress}) async {
    if (updater.isPackageManaged) return UpdateFlow.failed(updater.packageManagedMessage);
    if (!updater.canReplace) return UpdateFlow.failed(updater.isFolderProgram ? Updater.folderProgram : Updater.cannotReplace);
    // one install at a time: two would write one `.new` and the second swap would put the new file into `.old` (no way back)
    if (_installing) return UpdateFlow.failed(UpdateFlow.installRuns);
    _installing = true;
    try {
      return await _install(info, progress);
    } finally {
      _installing = false;
    }
  }

  bool _installing = false;

  Future<String?> _install(UpdateInfo info, void Function(String line)? progress) async {
    // U22b: an installed copy loads the new installer, ends and lets it replace the whole program folder.
    // Flutter desktop is always a folder program; portable builds update from the release page.
    if (!updater.isInstalled) return UpdateFlow.failed(Updater.folderProgram);
    if (!Updater.isSetup(info)) return UpdateFlow.failed(Updater.noInstaller);
    String file;
    try {
      file = await updater.download(info, progress: (f) => progress?.call(UpdateFlow.downloading(UpdateFlow.percent(f))));
    } on Object catch (e) {
      onError?.call(e);
      return UpdateFlow.failed(UpdateFlow.reasonOf(e, UpdateFlow.notDone));
    }
    void removeStaged() {
      try {
        updater.fs.delete(file);
      } on Object {
        // best-effort cleanup
      }
      final stageDir = parentOf(file);
      if (baseName(stageDir).startsWith('stage-')) {
        try {
          updater.fs.deleteDir(stageDir);
        } on Object {
          // best-effort cleanup
        }
      }
    }

    progress?.call(UpdateFlow.installing);
    // the checksum was taken while the file came in; between that and the start another
    // program could put its own file there (the same window 16 X62 closes for runtime installers)
    final needHold = guard.isWindows || rid.startsWith('win-');
    if (needHold && holdSetup == null) {
      removeStaged();
      return UpdateFlow.failed('Installer verification hold is not available on this system.');
    }
    HeldSetup? held;
    if (holdSetup != null) {
      held = holdSetup!(file, info.sha256);
      if (held == null || held.path.isEmpty) {
        removeStaged();
        return UpdateFlow.failed(Updater.setupChanged);
      }
    }
    final target = held?.path ?? file;
    var launched = false;
    var guardArmed = false;
    try {
      if (expectedPublisher.isNotEmpty) {
        final check = verifyPublisher;
        if (check == null) {
          return UpdateFlow.failed('Publisher signature check is not available on this system.');
        }
        final pubErr = check(target, expectedPublisher);
        if (pubErr != null) {
          return UpdateFlow.failed(pubErr);
        }
      }
      guard.begin(current, info.version, info.list);
      guardArmed = true;
      await launch(target, Updater.setupArgs);
      launched = true;
    } on Object catch (e) {
      if (guardArmed) guard.cancel();
      onError?.call(e);
      return UpdateFlow.failed(UpdateFlow.reasonOf(e, UpdateFlow.notDone));
    } finally {
      held?.release();
      if (!launched) removeStaged();
    }
    exit();
    return null;
  }
}
