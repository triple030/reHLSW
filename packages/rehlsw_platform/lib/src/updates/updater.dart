import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io' show Directory, File, FileSystemEntity, FileSystemEntityType, FileSystemException, Platform;
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:ffi/ffi.dart';

import '../common/clock.dart';
import '../common/crypto.dart';
import '../common/errors.dart';
import '../common/fs.dart';
import '../common/fs_io.dart';
import '../common/http.dart';
import '../common/json_bounded.dart';
import '../common/versions.dart';
import '../settings/data_folder.dart';
import 'flow.dart';
import 'update_list.dart';

export '../common/errors.dart' show LookError;

typedef _OpenProcessC = Pointer<Void> Function(Uint32 access, Int32 inherit, Uint32 pid);
typedef _OpenProcessD = Pointer<Void> Function(int access, int inherit, int pid);
typedef _GetExitCodeProcessC = Int32 Function(Pointer<Void> handle, Pointer<Uint32> exitCode);
typedef _GetExitCodeProcessD = int Function(Pointer<Void> handle, Pointer<Uint32> exitCode);
typedef _CloseHandleC = Int32 Function(Pointer<Void> handle);
typedef _CloseHandleD = int Function(Pointer<Void> handle);
typedef _GetLastErrorC = Uint32 Function();
typedef _GetLastErrorD = int Function();

/// A download that does not match its entry (size or length): counted as failed_download (U41).
class DownloadError extends DataError {
  DownloadError(super.message);
}

/// A download with another SHA-256: counted as failed_checksum.
class ChecksumError extends DataError {
  ChecksumError(super.message);
}

/// The self update (14): look, download, installer launch.
class Updater {
  Updater({
    required this.source,
    required this.plain,
    required this.fs,
    required this.clock,
    required this.program,
    required this.pid,
    required this.userAgent,
    this.publicKey = releasePublicKey,
    this.trustedKeys,
    this.tempDir,
    Map<String, String>? environment,
  }) : environment = environment ?? Platform.environment;

  final UpdateSource source;

  /// HTTP transport using the system certificate check.
  final HttpTransport plain;
  final Fs fs;
  final Clock clock;
  final String program;
  final int pid;
  final String userAgent;
  final String publicKey;
  final Map<String, String>? trustedKeys;
  final String? tempDir;
  final Map<String, String> environment;

  static const int maxHops = 5;
  static const Duration listTimeout = Duration(seconds: 20), downloadTimeout = Duration(minutes: 20), idleChunkTimeout = Duration(seconds: 60);
  static const String redirectRefused = 'The update redirects to a host reHLSW does not load from.';
  static const String cannotReplace = 'reHLSW cannot replace its own file here. Download it from the release page.';
  static const String packageManaged = 'reHLSW is managed by a system package manager. Update it with apt, dnf, or flatpak.';
  static const String folderProgram = UpdateFlow.folderProgram;
  static const String noInstaller = 'The update is not an installer. Download it from the release page.';
  static const String setupChanged = 'The installer changed after the download. Nothing was started.';
  static const String systemPackageMarker = '/usr/share/rehlsw/packaged';
  static const String flatpakInfoFile = '/.flatpak-info';

  /// The installer runs without questions, closes nothing by itself (the program ends first) and starts the program again (U22b).
  static const List<String> setupArgs = ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/RELAUNCH=1'];

  static final Random _secureRandom = Random.secure();
  String? _lastSetupFile;

  static String _nonceHex() {
    final sb = StringBuffer();
    for (var i = 0; i < 16; i++) {
      sb.write(_secureRandom.nextInt(16).toRadixString(16));
    }
    return sb.toString();
  }

  /// GET without automatic redirects: at most 5 followed, each over https to an allowed host (U11).
  Future<HttpAns> _get(String url, {required bool big, String? ifNoneMatch}) async {
    final cleanEtag = UpdateFlow.sanitizeEtag(ifNoneMatch);
    var u = Uri.parse(url);
    for (var hop = 0;; hop++) {
      final headers = <String, String>{
        'User-Agent': userAgent,
        if (cleanEtag != null) 'If-None-Match': cleanEtag,
      };
      final r = await plain.send(HttpReq('GET', u, headers: headers), timeout: big ? downloadTimeout : listTimeout);
      final loc = r.headers['location'];
      if (r.status == 304 || r.status < 300 || r.status > 399 || loc == null) return r;
      await r.drain();
      final nextUri = u.resolve(loc);
      final next = nextUri.toString();
      if (hop >= maxHops || nextUri.scheme.toLowerCase() != 'https' || !source.hostAllowed(next)) {
        throw LookError(redirectRefused);
      }
      u = nextUri;
    }
  }

  static String _opaqueEtag(String tag) => tag.startsWith('W/') ? tag.substring(2) : tag;

  static bool _etagWeakMatch(String a, String b) => _opaqueEtag(a) == _opaqueEtag(b);

  /// A newer version for this system, or null (U12 to U15). [lastPublished] / [onPublished]: update.published;
  /// [lastVersion] / [onVersion]: update.last_version; [onLooked]: update.lastCheck; [ifNoneMatch] / [onEtag]: conditional GET ETag handling.
  Future<UpdateInfo?> check({
    required String current,
    required String rid,
    required String lastPublished,
    String lastVersion = '',
    required void Function(String published) onPublished,
    void Function(String version)? onVersion,
    required void Function(String when) onLooked,
    String? ifNoneMatch,
    void Function(String etag, DateTime? until)? onEtag,
  }) async {
    final src = source.list;
    if (src.isEmpty) return null;
    if (!source.hostAllowed(src)) throw LookError(redirectRefused);
    final cleanIfNoneMatch = UpdateFlow.sanitizeEtag(ifNoneMatch);
    var r = await _get(src, big: false, ifNoneMatch: cleanIfNoneMatch);
    if (r.status == 304 && cleanIfNoneMatch != null) {
      await r.drain();
      final rawRespEtag = r.headers['etag'];
      if (rawRespEtag != null) {
        final respEtag = UpdateFlow.sanitizeEtag(rawRespEtag);
        if (respEtag == null || !_etagWeakMatch(respEtag, cleanIfNoneMatch)) {
          onEtag?.call('', null);
          r = await _get(src, big: false);
        } else {
          onLooked(clock.now().toUtc().toIso8601String());
          return null;
        }
      } else {
        onLooked(clock.now().toUtc().toIso8601String());
        return null;
      }
    }
    if (r.status == 404) {
      await r.drain();
      return null;
    }
    if (r.status < 200 || r.status > 299) {
      await r.drain();
      throw LookError('The update server answered ${r.status}.');
    }
    if ((r.contentLength ?? 0) > UpdateList.maxText) {
      await r.drain();
      throw DataError(UpdateList.tooBig);
    }
    final body = await readBounded(r.body, UpdateList.maxText, timeout: listTimeout);
    if (body == null) throw DataError(UpdateList.tooBig);
    String? pub;
    String? seenVersion;
    DateTime? manifestUntil;
    final info = UpdateList.read(utf8Lenient(body),
        current: current, rid: rid, publicKey: publicKey, trustedKeys: trustedKeys,
        lastPublished: lastPublished, lastVersion: lastVersion, source: source,
        published: (p) => pub = p, onVersion: (v) => seenVersion = v, onUntil: (u) => manifestUntil = u, now: clock.now().toUtc());
    onLooked(clock.now().toUtc().toIso8601String());
    if (pub != null) {
      final cmp = pub!.compareTo(lastPublished);
      if (cmp > 0) {
        onPublished(pub!);
        onVersion?.call(seenVersion ?? '');
      } else if (cmp == 0 && seenVersion != null) {
        final curVer = Version.parse(seenVersion);
        final prevVer = Version.parse(lastVersion);
        if (curVer != null && (prevVer == null || curVer > prevVer)) {
          onVersion?.call(seenVersion!);
        }
      }
    }
    if (info == null) {
      onEtag?.call(UpdateFlow.sanitizeEtag(r.headers['etag']) ?? '', manifestUntil);
    } else {
      onEtag?.call('', null);
    }
    return info;
  }

  /// U19a: the program is a folder of files (Flutter: the code in `data/app.so`, Linux `lib/libapp.so`, beside the
  /// engine library): swapping the one program file cannot update it (compat-release R5, until a package format exists).
  bool get isFolderProgram {
    if (program.isEmpty) return false;
    final dir = parentOf(program);
    return fs.exists(joinPath(joinPath(dir, 'data'), 'app.so')) || fs.exists(joinPath(joinPath(dir, 'lib'), 'libapp.so'));
  }

  /// U19b: an installed copy: the installer's `unins000.exe` stands beside the program. It updates by the new installer.
  bool get isInstalled => program.isNotEmpty && fs.exists(joinPath(parentOf(program), 'unins000.exe'));

  String _privateTempScope() {
    if (!Platform.isWindows) {
      try {
        final status = File('/proc/self/status').readAsStringSync();
        final m = RegExp(r'^Uid:\s+(\d+)', multiLine: true).firstMatch(status);
        if (m != null) return 'u${m.group(1)}';
      } on Object {
        // fallback to process-scoped path
      }
    }
    return 'p$pid';
  }

  String get _setupBaseDir {
    final explicit = (tempDir ?? '').trim();
    if (explicit.isNotEmpty) return joinPath(explicit, 'rehlsw-updates');
    final localAppData = (environment['LOCALAPPDATA'] ?? '').trim();
    if (localAppData.isNotEmpty) return joinPath(joinPath(localAppData, 'reHLSW'), 'updates');
    final appData = (environment['APPDATA'] ?? '').trim();
    if (appData.isNotEmpty) return joinPath(joinPath(appData, 'reHLSW'), 'updates');
    final xdgState = (environment['XDG_STATE_HOME'] ?? '').trim();
    if (xdgState.isNotEmpty) return joinPath(joinPath(xdgState, 'rehlsw'), 'updates');
    final xdgData = (environment['XDG_DATA_HOME'] ?? '').trim();
    if (xdgData.isNotEmpty) return joinPath(joinPath(xdgData, 'rehlsw'), 'updates');
    final home = (environment['HOME'] ?? '').trim();
    if (home.isNotEmpty) return joinPath(joinPath(joinPath(joinPath(home, '.local'), 'share'), 'rehlsw'), 'updates');
    final scoped = 'rehlsw-updates-${_privateTempScope()}';
    for (final k in const ['TEMP', 'TMP', 'TMPDIR']) {
      final v = (environment[k] ?? '').trim();
      if (v.isNotEmpty) return joinPath(v, scoped);
    }
    return joinPath(Directory.systemTemp.path, scoped);
  }

  /// Allocates a fresh unique staging path inside the user-private updates directory.
  String newSetupFile() => joinPath(joinPath(_setupBaseDir, 'stage-$pid-${_nonceHex()}'), 'rehlsw-update-setup.exe');

  /// The most recently staged installer path (or a newly allocated unique path inside the user-private updates directory).
  String get setupFile => _lastSetupFile ??= newSetupFile();

  /// The file of [i] is an installer: `...setup.exe` (the list of a release names it for Windows, U50).
  static bool isSetup(UpdateInfo i) => (Uri.tryParse(i.url)?.path ?? '').toLowerCase().endsWith('setup.exe');

  static bool _isSystemPackagePath(String path) {
    final p = path.replaceAll(r'\', '/');
    return p.startsWith('/usr/bin/') ||
        p.startsWith('/usr/lib/rehlsw/') ||
        p.startsWith('/usr/lib64/rehlsw/') ||
        p.startsWith('/usr/libexec/rehlsw/') ||
        p.startsWith('/opt/rehlsw/') ||
        p.startsWith('/app/bin/') ||
        p.startsWith('/app/lib/rehlsw/');
  }

  /// True when reHLSW was installed by a package manager (APT .deb, DNF .rpm, Flatpak, Snap, AppImage,
  /// or Microsoft Store MSIX) or carries a package marker beside its bundle or under /usr/share/rehlsw/.
  bool get isPackageManaged {
    if ((environment['FLATPAK_ID'] ?? '').trim().isNotEmpty) return true;
    if ((environment['SNAP'] ?? '').trim().isNotEmpty) return true;
    if ((environment['APPIMAGE'] ?? '').trim().isNotEmpty) return true;
    if (fs.exists(flatpakInfoFile)) return true;
    if (program.isEmpty) return false;
    if (fs.exists(joinPath(parentOf(program), '.packaged'))) return true;
    if (_isSystemPackagePath(program)) {
      if (fs.exists(systemPackageMarker)) return true;
      final p = program.replaceAll(r'\', '/');
      if (p.startsWith('/usr/bin/') ||
          p.startsWith('/usr/lib/rehlsw/') ||
          p.startsWith('/usr/lib64/rehlsw/') ||
          p.startsWith('/usr/libexec/rehlsw/') ||
          p.startsWith('/opt/rehlsw/') ||
          p.startsWith('/app/bin/') ||
          p.startsWith('/app/lib/rehlsw/')) {
        return true;
      }
    }
    return false;
  }

  /// True when `.packaged` next to [program] marks a Microsoft Store MSIX install (`package=msstore`).
  bool get isMsStoreManaged {
    if (program.isEmpty) return false;
    final raw = fs.read(joinPath(parentOf(program), '.packaged'));
    if (raw == null) return false;
    return utf8Lenient(raw).toLowerCase().contains('package=msstore');
  }

  /// Package-specific update instruction parsed from `.packaged` or environment markers.
  String get packageManagedMessage {
    if ((environment['FLATPAK_ID'] ?? '').trim().isNotEmpty || fs.exists(flatpakInfoFile)) {
      return 'reHLSW is managed by Flatpak. Update it with flatpak update.';
    }
    if ((environment['SNAP'] ?? '').trim().isNotEmpty) {
      return 'reHLSW is managed by Snap. Update it with snap refresh.';
    }
    if ((environment['APPIMAGE'] ?? '').trim().isNotEmpty) {
      return 'reHLSW is running as an AppImage. Download the new AppImage from the release page.';
    }
    for (final marker in [
      if (program.isNotEmpty) joinPath(parentOf(program), '.packaged'),
      systemPackageMarker,
    ]) {
      final raw = fs.read(marker);
      if (raw == null) continue;
      final text = utf8Lenient(raw).toLowerCase();
      if (text.contains('package=msstore')) return 'reHLSW is managed by Microsoft Store. Update it in Microsoft Store.';
      if (text.contains('package=deb')) return 'reHLSW is managed by APT. Update it with sudo apt update && sudo apt upgrade.';
      if (text.contains('package=rpm')) return 'reHLSW is managed by DNF/RPM. Update it with sudo dnf upgrade rehlsw.';
    }
    return packageManaged;
  }

  /// Read-only update checks run for any published copy (including portable ZIP and Linux folder builds)
  /// so users are notified of new releases even when [canReplace] is false.
  /// Package-managed installs disable automatic update checks.
  bool get canCheck => program.isNotEmpty && !DataFolders.developerRun(program) && !isPackageManaged && fs.exists(program);

  /// The program can replace itself: a published program (no developer run, not package-managed), the file exists,
  /// it is no folder program (U19a) or an installed one (U19b), its folder takes a probe `<program>.w<pid>` (U19).
  bool get canReplace {
    if (program.isEmpty || DataFolders.developerRun(program) || isPackageManaged || !fs.exists(program) || (isFolderProgram && !isInstalled)) return false;
    final probe = '$program.w$pid';
    final existed = fs.exists(probe);
    try {
      fs.write(probe, const []);
      fs.delete(probe);
      return true;
    } on FsError {
      return false;
    } finally {
      if (!existed && fs.exists(probe)) {
        try {
          fs.delete(probe);
        } on FsError {
          // best-effort probe cleanup
        }
      }
    }
  }

  /// Loads the update file into a fresh unique staging path (or [to]) and checks size and SHA-256 while writing (U16 to U18). Returns its path.
  Future<String> download(UpdateInfo i, {void Function(double fraction)? progress, String? to}) async {
    final target = to ?? newSetupFile();
    _lastSetupFile = target;
    final stageDir = parentOf(target);
    if (to == null) {
      final baseDir = _setupBaseDir;
      fs.mkdirs(baseDir);
      if (!Platform.isWindows && fs is IoFs) {
        if (FileSystemEntity.isLinkSync(baseDir)) {
          throw FsError('Refused to follow symbolic link: $baseDir');
        }
        fs.setMode(baseDir, 0x1C0);
      }
    }
    fs.mkdirs(stageDir);
    if (!Platform.isWindows && fs is IoFs) {
      if (FileSystemEntity.isLinkSync(stageDir)) {
        throw FsError('Refused to follow symbolic link: $stageDir');
      }
      fs.setMode(stageDir, 0x1C0);
    } else {
      try {
        if (fs.mode(stageDir) != null) fs.setMode(stageDir, 0x1C0);
      } on FsError {
        // best-effort owner-only permissions on custom Fs
      }
    }
    try {
      fs.delete(target);
    } on FsError {
      // left for the clean up at the next start
    }
    final r = await _get(i.url, big: true);
    if (r.status < 200 || r.status > 299) {
      await r.drain();
      throw LookError('The download server answered ${r.status}.');
    }
    final out = fs.open(target);
    void removeTarget() {
      try {
        fs.delete(target);
      } on FsError {
        // left for the clean up at the next start
      }
      if (to == null) {
        try {
          fs.deleteDir(stageDir);
        } on FsError {
          // left for the clean up at the next start
        }
      }
    }

    final cl = r.contentLength;
    if (cl != null && cl != i.size) {
      out.close();
      removeTarget();
      await r.drain();
      throw DownloadError('The file has another size than the list says.');
    }
    final digest = _DigestSink();
    final hash = c.sha256.startChunkedConversion(digest);
    final deadline = clock.now().add(downloadTimeout);
    final chunkLimit = idleChunkTimeout < downloadTimeout ? idleChunkTimeout : downloadTimeout;
    var done = 0;
    try {
      await for (final chunk in r.body.timeout(chunkLimit)) {
        if (clock.now().isAfter(deadline)) {
          throw DownloadError('The download timed out.');
        }
        done += chunk.length;
        if (done > i.size) throw DownloadError('The file is bigger than the list says.');
        out.add(chunk);
        hash.add(chunk);
        progress?.call(done / i.size);
      }
    } on TimeoutException {
      out.close();
      removeTarget();
      throw DownloadError('The download timed out.');
    } on Object {
      out.close();
      removeTarget();
      rethrow;
    }
    out.close();
    if (done != i.size) {
      removeTarget();
      throw DownloadError('The download is incomplete.');
    }
    hash.close();
    if (digest.value.toString() != i.sha256) {
      removeTarget();
      throw ChecksumError('The checksum does not match. Nothing was changed.');
    }
    final m = fs.mode(program);
    if (m != null) fs.setMode(target, m & 0x1C0);
    fs.markDownloaded(target, hostUrl: i.url);
    return target;
  }

  static const Duration _recentStageWindow = Duration(minutes: 10);

  static bool _isPidAlive(int otherPid) {
    if (otherPid <= 0) return false;
    if (Platform.isLinux) {
      return Directory('/proc/$otherPid').existsSync();
    }
    if (Platform.isWindows) {
      try {
        final kernel = DynamicLibrary.open('kernel32.dll');
        final openProcess = kernel.lookupFunction<_OpenProcessC, _OpenProcessD>('OpenProcess');
        final getExitCode = kernel.lookupFunction<_GetExitCodeProcessC, _GetExitCodeProcessD>('GetExitCodeProcess');
        final closeHandle = kernel.lookupFunction<_CloseHandleC, _CloseHandleD>('CloseHandle');
        final getLastError = kernel.lookupFunction<_GetLastErrorC, _GetLastErrorD>('GetLastError');
        const queryLimited = 0x1000;
        const stillActive = 259;
        const accessDenied = 5;
        final h = openProcess(queryLimited, 0, otherPid);
        if (h == nullptr) return getLastError() == accessDenied;
        final code = calloc<Uint32>();
        try {
          final ok = getExitCode(h, code);
          return ok != 0 && code.value == stillActive;
        } finally {
          calloc.free(code);
          closeHandle(h);
        }
      } on Object {
        return false;
      }
    }
    return false;
  }

  bool _isRecentlyModified(String path) {
    if (fs is! IoFs) return false;
    try {
      final stat = File(path).statSync();
      if (stat.type == FileSystemEntityType.notFound) return false;
      final age = DateTime.now().difference(stat.modified);
      return age < _recentStageWindow;
    } on FileSystemException {
      return false;
    }
  }

  static int? _stagePidOf(String name) {
    final m = RegExp(r'^stage-(\d+)-').firstMatch(name);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// Each move up to 20 times, 500 ms apart, on in use and access errors; any other error stops the step (U20).
  static Future<bool> retry(Clock clock, void Function() step) async {
    for (var i = 0; i < 20; i++) {
      try {
        step();
        return true;
      } on FsError catch (e) {
        if (!e.retry || i == 19) return false;
        await clock.sleep(const Duration(milliseconds: 500));
      }
    }
    return false;
  }

  /// At start, in the background: what an update left (U32). [keepOld]: the try is not over, `.old` is its way back.
  Future<void> cleanUp({bool keepOld = false}) async {
    final filesToClean = <String>[
      if (!keepOld) '$program.old',
      '$program.bad',
      if (_lastSetupFile != null) _lastSetupFile!,
      '$program.setup.exe',
      if (program.isNotEmpty) '$program.w$pid',
    ];
    if (program.isNotEmpty) {
      final dir = parentOf(program);
      final probePrefix = '${baseName(program)}.w';
      for (final name in fs.list(dir)) {
        if (!name.startsWith(probePrefix)) continue;
        final probePid = int.tryParse(name.substring(probePrefix.length));
        if (probePid == null) continue;
        final path = joinPath(dir, name);
        if (probePid != pid && (_isPidAlive(probePid) || _isRecentlyModified(path))) continue;
        filesToClean.add(path);
      }
    }
    for (final f in filesToClean) {
      for (var i = 0; i < 3 && fs.exists(f); i++) {
        try {
          fs.delete(f);
        } on FsError {
          await clock.sleep(const Duration(milliseconds: 300));
        }
      }
    }
    final base = _setupBaseDir;
    if (fs.dirExists(base)) {
      for (final name in fs.list(base)) {
        if (!name.startsWith('stage-')) continue;
        final sub = joinPath(base, name);
        final stagePid = _stagePidOf(name);
        if (stagePid != pid) {
          if (stagePid != null && _isPidAlive(stagePid)) continue;
          if (_isRecentlyModified(sub)) continue;
        }
        for (var i = 0; i < 3 && fs.dirExists(sub); i++) {
          try {
            fs.deleteDir(sub);
          } on FsError {
            await clock.sleep(const Duration(milliseconds: 300));
          }
        }
      }
    }
  }
}

class _DigestSink implements Sink<c.Digest> {
  late c.Digest value;
  @override
  void add(c.Digest data) => value = data;
  @override
  void close() {}
}

/// Release tool (14 U42): the signed update.json for the program files.
abstract final class ReleaseManifest {
  static const int maxPayload = 48 * 1024;

  /// Notes file: `## N.N.N` starts a version, other `#` lines are comments; at most 20 versions, 1500 characters and 40 lines each.
  static List<UpdateNote> readNotes(String text) {
    final all = <(String, List<String>)>[];
    for (final raw in const LineSplitter().convert(text)) {
      final l = raw.trimRight();
      if (l.startsWith('## ')) {
        final v = l.substring(3).trim();
        if (!RegExp(r'^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,5}$').hasMatch(v)) throw DataError('not a version: $l');
        if (all.any((n) => n.$1 == v)) throw DataError('version twice: $v');
        all.add((v, <String>[]));
      } else if (l.startsWith('#')) {
        continue;
      } else if (all.isNotEmpty) {
        all.last.$2.add(l);
      }
    }
    final out = <UpdateNote>[];
    for (final (v, lines) in all.take(20)) {
      final t = String.fromCharCodes(lines.join('\n').trim().codeUnits.where((x) => x == 10 || !(x < 0x20 || (x >= 0x7F && x <= 0x9F) || _format(x))));
      if (t.length > 1500 || '\n'.allMatches(t).length >= 40) throw DataError('notes of $v are too long (1500 characters, 40 lines)');
      if (t.isNotEmpty) out.add(UpdateNote(v, t));
    }
    return out;
  }

  static bool _format(int x) => x == 0xAD || (x >= 0x200B && x <= 0x200F) || (x >= 0x202A && x <= 0x202E) || (x >= 0x2060 && x <= 0x2064) ||
      (x >= 0x2066 && x <= 0x206F) || x == 0xFEFF;

  /// The signed update.json text, reading the private key only from the environment (REHLSW_UPDATE_KEY, PEM).
  static String sign(List<int> payload, String? pem, {String? keyId}) {
    if (pem == null || pem.isEmpty) throw DataError('REHLSW_UPDATE_KEY (PEM of the private key) is not set');
    final k = p256PrivateKeyFromPem(pem);
    if (k == null) throw DataError('REHLSW_UPDATE_KEY is no P-256 private key');
    return signedEnvelope(payload, k, keyId: keyId);
  }

  /// The payload bytes; [files]: rid to (file name, bytes). Throws [DataError] with the refusal.
  static Uint8List payload({
    required String version,
    required String baseUrl,
    required Map<String, (String name, List<int> bytes)> files,
    required List<UpdateNote> notes,
    required DateTime now,
    String? rotateKey,
  }) {
    if (!RegExp(r'^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,5}$').hasMatch(version)) throw DataError('version as 0.2.34');
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    if (!base.startsWith('https://')) throw DataError('https only');
    if (files.isEmpty) throw DataError('no program file given');
    if (rotateKey != null && rotateKey.isNotEmpty && p256PublicKey(rotateKey) == null) {
      throw DataError('rotateKey is no valid P-256 public key');
    }
    final fm = <String, Object?>{};
    for (final k in (files.keys.toList()..sort())) {
      if (!UpdateList.rids.contains(k)) throw DataError('files as win-x64=PATH or linux-x64=PATH: $k');
      final (name, bytes) = files[k]!;
      fm[k] = {'url': '$base/${Uri.encodeComponent(name)}', 'size': bytes.length, 'sha256': c.sha256.convert(bytes).toString()};
    }
    String two(int n) => n.toString().padLeft(2, '0');
    final d = now.toUtc();
    final untilDt = d.add(const Duration(days: 180));
    final untilStr = '${untilDt.year}-${two(untilDt.month)}-${two(untilDt.day)}T${two(untilDt.hour)}:${two(untilDt.minute)}:${two(untilDt.second)}Z';
    final p = utf8.encode(jsonEncode({
      'schema': 1, 'version': version, 'published': '${d.year}-${two(d.month)}-${two(d.day)}', 'until': untilStr, 'files': fm,
      'notes': [for (final n in notes) n.toJson()],
      if (rotateKey != null && rotateKey.isNotEmpty) 'rotateKey': rotateKey,
    }));
    if (p.length > maxPayload) throw DataError('the list is too big (the client reads at most 64 KB): shorten the notes');
    return Uint8List.fromList(p);
  }
}
