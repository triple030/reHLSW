import 'dart:async';
import 'dart:convert' show LineSplitter, Utf8Decoder;
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data' show BytesBuilder;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:rehlsw_core/io.dart' show windowsTool;
import 'package:rehlsw_core/rehlsw_core.dart'
    show JobObject, matchesProcessName, ownBaseModBySteamApp, sharedSteamProcessNames;

import 'desktop_platform.dart';
import 'linux_runner.dart' show linuxChildProcessEnv;
import 'win32.dart';

/// The desktop platform of this system.
DesktopPlatform hostDesktop() => Platform.isWindows
    ? const WinDesktopPlatform()
    : Platform.isLinux
    ? const LinuxDesktopPlatform()
    : const StubDesktopPlatform();

/// A Windows system program by its full path (16 X60b): `explorer.exe` in the Windows folder, every other one in its
/// system folder; never a bare name, which the system looks up in the program's and the working folder first.
String systemTool(String name) {
  if (!Platform.isWindows) {
    return name;
  }
  if (name.toLowerCase() == 'explorer.exe') {
    final root = Platform.environment['SystemRoot'] ?? Platform.environment['windir'] ?? r'C:\Windows';
    final p = '$root\\explorer.exe';
    return RegExp(r'^[A-Za-z]:\\').hasMatch(root) && File(p).existsSync() ? p : name;
  }
  return windowsTool(name);
}

/// Resolves a POSIX system executable to an existing absolute path from trusted
/// system directories, falling back to the first candidate path so PATH cannot hijack it.
String posixTool(
  String name, {
  List<String>? candidates,
  bool Function(String path)? exists,
}) {
  if (name.startsWith('/')) {
    return name;
  }
  final list = candidates ?? <String>['/usr/bin/$name', '/bin/$name', '/usr/local/bin/$name'];
  final check = exists ?? (String p) => File(p).existsSync();
  for (final p in list) {
    if (check(p)) {
      return p;
    }
  }
  return list.isNotEmpty ? list.first : '/usr/bin/$name';
}

/// A path as one program argument: a relative name that starts with `-` would be read as an option by xdg-open or zenity.
String cliPath(String path) => path.startsWith('-') ? './$path' : path;

/// Pure lexical safety check for local desktop paths passed to file managers or OS openers.
/// Rejects empty/oversized paths, ASCII control chars (including NUL/CR/LF), double quotes,
/// raw `..` parent-traversal segments, and Windows UNC/device namespaces (`\\...`, `//...`).
bool isSafeLocalDesktopPath(String path, {required bool windows}) {
  if (path.isEmpty || path.length > 4096) {
    return false;
  }
  for (final u in path.codeUnits) {
    if (u < 0x20 || u == 0x7F || u == 0x22) {
      return false;
    }
  }
  if (windows && path.length >= 2 && (path[0] == r'\' || path[0] == '/') && (path[1] == r'\' || path[1] == '/')) {
    return false;
  }
  final segs = windows ? path.split(RegExp(r'[\\/]')) : path.split('/');
  for (final seg in segs) {
    if (seg == '..') {
      return false;
    }
  }
  return true;
}

/// Validates and canonicalizes an existing local file or directory path before launching a file manager.
/// Runs lexical checks before touching the filesystem and re-validates the resolved target.
String? resolveExistingDesktopPath(
  String path, {
  required bool allowFile,
  required bool allowDirectory,
  bool? windows,
  FileSystemEntityType Function(String path)? entityTypeOf,
  String Function(String path)? resolveSymlinks,
}) {
  final isWin = windows ?? Platform.isWindows;
  if (!isSafeLocalDesktopPath(path, windows: isWin)) {
    return null;
  }
  try {
    final bool isFile;
    final bool isDir;
    if (entityTypeOf != null) {
      final t = entityTypeOf(path);
      isFile = allowFile && t == FileSystemEntityType.file;
      isDir = !isFile && allowDirectory && t == FileSystemEntityType.directory;
    } else {
      isFile = allowFile && File(path).existsSync();
      isDir = !isFile && allowDirectory && Directory(path).existsSync();
    }
    if (!isFile && !isDir) {
      return null;
    }
    final resolved = resolveSymlinks != null
        ? resolveSymlinks(path)
        : (isFile ? File(path).resolveSymbolicLinksSync() : Directory(path).resolveSymbolicLinksSync());
    if (!isSafeLocalDesktopPath(resolved, windows: isWin)) {
      return null;
    }
    return resolved;
  } on Object {
    return null;
  }
}

/// Builds safe `open` arguments for revealing a canonical path in macOS Finder (`open -R -- <path>`).
List<String>? macosRevealFileArgs(String canonicalPath) {
  if (!isSafeLocalDesktopPath(canonicalPath, windows: false)) {
    return null;
  }
  return <String>['-R', '--', cliPath(canonicalPath)];
}

class WinDesktopPlatform extends DesktopPlatform {
  const WinDesktopPlatform();

  @override
  bool get isWindows => true;

  @override
  bool get isLinux => false;

  @override
  String get folderOpener => systemTool('explorer.exe'); // by its full path, as every other start of it

  @override
  bool reduceMotion() => Win32.animationsOff();

  /// True when the Windows install carries a `.packaged` marker beside [exePath] (such as an MSIX Store package
  /// declaring `windows.protocol` in `AppxManifest.xml`), so the app must not overwrite HKCU directly.
  static bool isWindowsDeepLinkManagedExternally(
    String exePath, {
    bool Function(String path)? fileExists,
  }) {
    final p = exePath.trim();
    if (p.isEmpty) {
      return false;
    }
    final norm = p.replaceAll(r'\', '/');
    final slash = norm.lastIndexOf('/');
    if (slash <= 0) {
      return false;
    }
    final dir = p.substring(0, slash);
    final sep = p.contains(r'\') ? r'\' : '/';
    final marker = '$dir$sep.packaged';
    final exists = fileExists ?? (String path) => File(path).existsSync();
    try {
      return exists(marker);
    } on Object {
      return false;
    }
  }

  @override
  bool isDeepLinkRegistered(String exePath) {
    if (isWindowsDeepLinkManagedExternally(exePath)) {
      return true;
    }
    return Win32.isSchemeRegistered(exePath);
  }

  @override
  Future<bool> registerDeepLink(String exePath) async {
    if (isWindowsDeepLinkManagedExternally(exePath)) {
      return false;
    }
    return Win32.registerScheme(exePath, userAction: isExplicitDeepLink);
  }

  @override
  Future<bool> unregisterDeepLink(String exePath) async {
    if (isWindowsDeepLinkManagedExternally(exePath)) {
      return false;
    }
    return Win32.unregisterScheme(exePath, userAction: isExplicitDeepLink);
  }

  static T _runWinComDialog<T>(T Function() fn) {
    final ole = DynamicLibrary.open('ole32.dll');
    final init = ole.lookupFunction<Int32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('CoInitializeEx');
    final uninit = ole.lookupFunction<Void Function(), void Function()>('CoUninitialize');
    final hr = init(nullptr, 0x2 | 0x4); // COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE
    try {
      return fn();
    } finally {
      if (hr == 0 || hr == 1) {
        uninit();
      }
    }
  }

  static void _winShellOpen(String targetPathOrUrl) {
    final shell = DynamicLibrary.open('shell32.dll');
    final open = shell.lookupFunction<
        IntPtr Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Int32),
        int Function(int, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, int)>('ShellExecuteW');
    final verb = 'open'.toNativeUtf16();
    final target = targetPathOrUrl.toNativeUtf16();
    try {
      open(0, verb, target, nullptr, nullptr, 1); // SW_SHOWNORMAL
    } finally {
      calloc
        ..free(verb)
        ..free(target);
    }
  }

  /// Native Win32 Shell reveal via `SHOpenFolderAndSelectItems` (avoids `explorer.exe` CLI parsing
  /// so filenames with spaces or commas are selected safely).
  static bool _winShellRevealFile(String canonicalPath) {
    final ole = DynamicLibrary.open('ole32.dll');
    final init = ole.lookupFunction<Int32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('CoInitializeEx');
    final uninit = ole.lookupFunction<Void Function(), void Function()>('CoUninitialize');
    const rpcEChangedMode = -2147417850; // 0x80010106
    final comHr = init(nullptr, 0x2 | 0x4); // COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE
    if (comHr < 0 && comHr != rpcEChangedMode) {
      return false;
    }
    try {
      final shell = DynamicLibrary.open('shell32.dll');
      final create = shell.lookupFunction<Pointer<Uint8> Function(Pointer<Utf16>), Pointer<Uint8> Function(Pointer<Utf16>)>(
        'ILCreateFromPathW',
      );
      final select = shell.lookupFunction<
          Int32 Function(Pointer<Uint8>, Uint32, Pointer<Pointer<Uint8>>, Uint32),
          int Function(Pointer<Uint8>, int, Pointer<Pointer<Uint8>>, int)>('SHOpenFolderAndSelectItems');
      final freeId = shell.lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('ILFree');
      final target = canonicalPath.toNativeUtf16();
      Pointer<Uint8> pidl = nullptr;
      try {
        pidl = create(target);
        if (pidl == nullptr) {
          return false;
        }
        return select(pidl, 0, nullptr, 0) >= 0;
      } finally {
        if (pidl != nullptr) {
          freeId(pidl);
        }
        calloc.free(target);
      }
    } finally {
      if (comHr == 0 || comHr == 1) {
        uninit();
      }
    }
  }

  static String? _trustedExplorerPath() {
    final exe = systemTool('explorer.exe');
    return RegExp(r'^[A-Za-z]:\\').hasMatch(exe) && File(exe).existsSync() ? exe : null;
  }

  /// Validates and builds safe `explorer.exe` arguments for opening a canonical folder.
  /// Rejects commas, quotes, control chars, traversal, UNC/device paths, and leading `-` or `/`.
  static List<String>? explorerOpenFolderArgs(String canonicalDir) {
    if (!isSafeLocalDesktopPath(canonicalDir, windows: true) ||
        canonicalDir.startsWith('-') ||
        canonicalDir.startsWith('/') ||
        canonicalDir.contains(',')) {
      return null;
    }
    return <String>[canonicalDir];
  }

  /// Validates and builds safe `explorer.exe /select,` arguments for revealing a canonical path.
  /// Keeps `/select,` separate so Dart quotes only the path on spaces, and rejects commas/quotes/control chars.
  static List<String>? explorerRevealFileArgs(String canonicalPath) {
    if (!isSafeLocalDesktopPath(canonicalPath, windows: true) ||
        canonicalPath.startsWith('-') ||
        canonicalPath.startsWith('/') ||
        canonicalPath.contains(',')) {
      return null;
    }
    return <String>['/select,', canonicalPath];
  }

  /// A file dialog: with an owner ([pickOwner]) in a helper isolate, so only the owner waits for it (13 S52i); without
  /// one on this thread as before.
  static Future<String?> _pick(String title, {String? filter}) async {
    final owner = pickOwner;
    if (owner == 0) {
      return Win32.pickExe(title, filter: filter);
    }
    return Isolate.run(() => Win32.pickExeOwned(title, owner, filter: filter));
  }

  @override
  Future<String?> pickExe(String title) => _pick(title);

  @override
  Future<String?> pickGameFile(String title) =>
      _pick(title, filter: 'Programs and game files (*.exe, *.rehlsw-game.yml)\u0000*.exe;*.rehlsw-game.yml\u0000All files\u0000*.*\u0000\u0000');

  @override
  Future<String?> pickOpenFile(String title, {String folder = '', String? filter}) {
    final owner = pickOwner;
    return Isolate.run(() => _runWinComDialog(() => Win32.pickExe(title, folder: folder, filter: filter, owner: owner)));
  }

  @override
  Future<String?> pickSaveFile(String title, {String folder = '', String defaultName = ''}) {
    final owner = pickOwner;
    return Isolate.run(() => _runWinComDialog(() => Win32.pickSaveFile(title, folder: folder, defaultName: defaultName, owner: owner)));
  }

  @override
  Future<String?> pickImage(String title) => _pick(title, filter: Win32.imageFilter);

  @override
  Future<String?> pickFolder(String title) => Isolate.run(() => _runWinComDialog(() => Win32.pickFolder(title)));

  @override
  int? freeBytes(String path) => Win32.freeBytes(path);

  @override
  String? desktopDir() => Win32.desktopDir();

  @override
  List<int>? itemIdList(String path) => Win32.itemIdList(path);

  @override
  void openFolder(String path) {
    final canonical = resolveExistingDesktopPath(path, allowFile: false, allowDirectory: true, windows: true);
    if (canonical == null) {
      return;
    }
    final args = explorerOpenFolderArgs(canonical);
    final exe = _trustedExplorerPath();
    if (args != null && exe != null) {
      unawaited(Process.start(exe, args, runInShell: false).then<void>((_) {}, onError: (_) {}));
      return;
    }
    unawaited(Isolate.run(() => _runWinComDialog(() => _winShellOpen(canonical))).then<void>((_) {}, onError: (_) {}));
  }

  @override
  void revealFile(String filePath) {
    final canonical = resolveExistingDesktopPath(filePath, allowFile: true, allowDirectory: true, windows: true);
    if (canonical == null) {
      return;
    }
    unawaited(
      Isolate.run(() => _winShellRevealFile(canonical)).then<void>((ok) {
        if (ok) {
          return;
        }
        final args = explorerRevealFileArgs(canonical);
        final exe = _trustedExplorerPath();
        if (args != null && exe != null) {
          unawaited(Process.start(exe, args, runInShell: false).then<void>((_) {}, onError: (_) {}));
        } else {
          openFolder(Directory(canonical).existsSync() ? canonical : File(canonical).parent.path);
        }
      }, onError: (_) {}),
    );
  }

  @override
  void openHttpsUrl(String url) {
    if (isSafeHttpsUrl(url)) {
      unawaited(Isolate.run(() => _runWinComDialog(() => _winShellOpen(url))).then<void>((_) {}, onError: (_) {}));
    }
  }

  @override
  JobObject? jobFor(int pid) => Win32.jobFor(pid);

  @override
  Set<String> runningNames() => Win32.runningNames();

  @override
  bool? isSteamAppRunning(int appId, {String exePath = '', String modFolder = ''}) =>
      Win32.isSteamAppRunning(appId, exePath: exePath);

  @override
  Future<List<String>> fontFamilies() async {
    try {
      return await Isolate.run(Win32.fontFamilies);
    } on Object {
      return const <String>[];
    }
  }
}

/// Linux file/folder dialog backend.
enum LinuxDialogTool { zenity, kdialog }

class LinuxDesktopPlatform extends DesktopPlatform {
  const LinuxDesktopPlatform();

  /// Desktop entry filename used for XDG custom URL scheme registration.
  static const String urlHandlerDesktopFile = 'rehlsw-url-handler.desktop';

  static const String _zenityImageFilter = 'Images | *.png *.jpg *.jpeg *.bmp *.ico *.webp';
  static const String _kdialogImageFilter = 'Images (*.png *.jpg *.jpeg *.bmp *.ico *.webp)';
  static const int _maxDfBlocks = 0x7fffffffffffffff ~/ 1024;

  static final RegExp _validScheme = RegExp(r'^[a-z][a-z0-9+.-]{0,63}$');
  static final RegExp _unsafeExecChar = RegExp(r'''[\x00-\x1F\x7F"'`\$\\;|&<>%]''');
  static final RegExp _dfPkRow = RegExp(r'\s+(\d+)\s+(\d+)\s+(-?\d+)\s+(?:\d+%|-)(\s|$)');
  static final RegExp _trailingParenGroup = RegExp(r'\s*\([^()]*\)\s*$');
  static final RegExp _kdialogFilterPattern = RegExp(r'^(.+?)\s*\(([^()]+)\)$');
  static final RegExp _ctrlChar = RegExp(r'[\x00-\x1F\x7F]');

  static int _tmpCounter = 0;

  static FileSystemEntityType _defaultEntityType(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false);

  static bool _desktopDirCached = false;
  static String? _cachedDesktopDir;

  /// Clears cached `xdg-user-dir` lookup result (for tests).
  static void resetDesktopDirCache() {
    _desktopDirCached = false;
    _cachedDesktopDir = null;
  }

  @override
  bool get isWindows => false;

  @override
  bool get isLinux => true;

  @override
  String get folderOpener => posixTool('xdg-open', candidates: const <String>['/usr/bin/xdg-open', '/bin/xdg-open']);

  /// Validates and normalizes a URL scheme (RFC 3986, lowercase, max 64 chars).
  static String? sanitizeScheme(String scheme) {
    final s = scheme.trim().toLowerCase();
    return _validScheme.hasMatch(s) ? s : null;
  }

  /// Validates an absolute POSIX executable path for safe use in a Desktop Entry `Exec=` line.
  static String? sanitizeDesktopExePath(String exePath) {
    final p = exePath.trim();
    if (p.isEmpty || p.length > 4096 || !p.startsWith('/') || _unsafeExecChar.hasMatch(p)) {
      return null;
    }
    return p;
  }

  /// Builds the `.desktop` file contents for registering [scheme] to launch [exePath].
  /// Returns `null` if either [scheme] or [exePath] fails validation.
  static String? buildDeepLinkDesktopEntry(String scheme, String exePath) {
    final cleanScheme = sanitizeScheme(scheme);
    final cleanExe = sanitizeDesktopExePath(exePath);
    if (cleanScheme == null || cleanExe == null) {
      return null;
    }
    return '[Desktop Entry]\n'
        'Type=Application\n'
        'Name=reHLSW\n'
        'Exec="$cleanExe" %u\n'
        'NoDisplay=true\n'
        'Terminal=false\n'
        'MimeType=x-scheme-handler/$cleanScheme;\n';
  }

  static String _trimTrailingSlashes(String path) {
    var end = path.length;
    while (end > 1 && path.codeUnitAt(end - 1) == 0x2F) {
      end--;
    }
    return path.substring(0, end);
  }

  /// Resolves `$XDG_DATA_HOME/applications/rehlsw-url-handler.desktop` or `~/.local/share/applications/...`.
  static String? deepLinkDesktopPath(Map<String, String> env) {
    final xdg = (env['XDG_DATA_HOME'] ?? '').trim();
    final String base;
    if (xdg.isNotEmpty && !xdg.codeUnits.any((u) => u < 0x20 || u == 0x7F)) {
      base = _trimTrailingSlashes(xdg);
    } else {
      final home = (env['HOME'] ?? '').trim();
      if (home.isEmpty || home.codeUnits.any((u) => u < 0x20 || u == 0x7F)) {
        return null;
      }
      final cleanHome = _trimTrailingSlashes(home);
      base = cleanHome == '/' ? '/.local/share' : '$cleanHome/.local/share';
    }
    return '$base/applications/$urlHandlerDesktopFile';
  }

  /// True when the Linux install is managed by a package manager (`.packaged` next to [exePath])
  /// or runs inside Flatpak (`FLATPAK_ID` set), so the app should not manage its own `.desktop` handler.
  static bool isLinuxDeepLinkManagedExternally(
    String exePath, {
    Map<String, String>? environment,
    bool Function(String path)? fileExists,
  }) {
    final env = environment ?? Platform.environment;
    if ((env['FLATPAK_ID'] ?? '').trim().isNotEmpty) {
      return true;
    }
    final cleanExe = sanitizeDesktopExePath(exePath);
    if (cleanExe == null) {
      return false;
    }
    final slash = cleanExe.lastIndexOf('/');
    final dir = slash <= 0 ? '/' : cleanExe.substring(0, slash);
    final marker = dir == '/' ? '/.packaged' : '$dir/.packaged';
    final exists = fileExists ?? (String p) => File(p).existsSync();
    try {
      return exists(marker);
    } on Object {
      return false;
    }
  }

  /// Registers [scheme] as an XDG URL handler launching [exePath] (non-fatal).
  /// Writes the `.desktop` file atomically via temp file + rename and refuses symlink targets.
  static Future<bool> registerLinuxDeepLink(
    String scheme,
    String exePath, {
    bool userAction = true,
    Map<String, String>? environment,
    Future<ProcessResult> Function(String executable, List<String> arguments)? runProcess,
    FileSystemEntityType Function(String path)? entityTypeOf,
    bool Function(String path)? fileExists,
  }) async {
    final env = environment ?? Platform.environment;
    if (!userAction || isLinuxDeepLinkManagedExternally(exePath, environment: env, fileExists: fileExists)) {
      return false;
    }
    final cleanScheme = sanitizeScheme(scheme);
    final content = buildDeepLinkDesktopEntry(scheme, exePath);
    final desktopPath = deepLinkDesktopPath(env);
    if (cleanScheme == null || content == null || desktopPath == null) {
      return false;
    }
    final typeOf = entityTypeOf ?? _defaultEntityType;
    File? tmpFile;
    var wroteFile = false;
    String? prevContent;
    void rollbackDesktopFile() {
      if (!wroteFile) {
        return;
      }
      try {
        if (typeOf(desktopPath) == FileSystemEntityType.file) {
          if (prevContent != null) {
            File(desktopPath).writeAsStringSync(prevContent, flush: true);
          } else {
            File(desktopPath).deleteSync();
          }
        }
      } on Object {
        // best effort rollback
      }
    }

    try {
      final file = File(desktopPath);
      file.parent.createSync(recursive: true);
      final targetType = typeOf(desktopPath);
      if (targetType == FileSystemEntityType.link || targetType == FileSystemEntityType.directory) {
        return false;
      }
      if (targetType == FileSystemEntityType.file) {
        prevContent = file.readAsStringSync();
      }
      final needsWrite = prevContent != content;
      if (needsWrite) {
        final sep = Platform.pathSeparator;
        final tmpPath = '${file.parent.path}$sep.$urlHandlerDesktopFile.tmp.$pid.${++_tmpCounter}';
        if (typeOf(tmpPath) != FileSystemEntityType.notFound) {
          return false;
        }
        tmpFile = File(tmpPath);
        tmpFile.writeAsStringSync(content, flush: true);
        final recheckType = typeOf(desktopPath);
        if (recheckType == FileSystemEntityType.link || recheckType == FileSystemEntityType.directory) {
          tmpFile.deleteSync();
          tmpFile = null;
          return false;
        }
        tmpFile.renameSync(desktopPath);
        tmpFile = null;
        wroteFile = true;
      }
      final childEnv = linuxChildProcessEnv(parentEnv: environment);
      final runner = runProcess ??
          (String exe, List<String> args) => Process.run(
            posixTool(exe),
            args,
            environment: childEnv.environment,
            includeParentEnvironment: childEnv.includeParentEnvironment,
            runInShell: false,
          );
      final res = await runner(
        'xdg-mime',
        <String>['default', urlHandlerDesktopFile, 'x-scheme-handler/$cleanScheme'],
      );
      if (res.exitCode != 0) {
        rollbackDesktopFile();
        return false;
      }
      return true;
    } on Object {
      try {
        if (tmpFile != null && tmpFile.existsSync()) {
          tmpFile.deleteSync();
        }
      } on Object {
        // best effort cleanup
      }
      rollbackDesktopFile();
      return false;
    }
  }

  /// Removes the XDG URL handler `.desktop` file when it points to [exePath] (non-fatal).
  static Future<bool> unregisterLinuxDeepLink(
    String exePath, {
    bool userAction = true,
    Map<String, String>? environment,
    FileSystemEntityType Function(String path)? entityTypeOf,
    bool Function(String path)? fileExists,
  }) async {
    final env = environment ?? Platform.environment;
    if (!userAction || isLinuxDeepLinkManagedExternally(exePath, environment: env, fileExists: fileExists)) {
      return false;
    }
    final cleanExe = sanitizeDesktopExePath(exePath);
    final desktopPath = deepLinkDesktopPath(env);
    if (cleanExe == null || desktopPath == null) {
      return false;
    }
    final typeOf = entityTypeOf ?? _defaultEntityType;
    try {
      if (typeOf(desktopPath) != FileSystemEntityType.file) {
        return false;
      }
      final file = File(desktopPath);
      if (!file.readAsStringSync().contains('Exec="$cleanExe" %u')) {
        return false;
      }
      file.deleteSync();
      return true;
    } on Object {
      return false;
    }
  }

  /// Read-only check: true when the XDG URL handler `.desktop` file exists and opens [exePath] (or is managed externally).
  static bool isLinuxDeepLinkRegistered(
    String exePath, {
    Map<String, String>? environment,
    FileSystemEntityType Function(String path)? entityTypeOf,
    bool Function(String path)? fileExists,
  }) {
    final env = environment ?? Platform.environment;
    if (isLinuxDeepLinkManagedExternally(exePath, environment: env, fileExists: fileExists)) {
      return true;
    }
    final cleanExe = sanitizeDesktopExePath(exePath);
    final desktopPath = deepLinkDesktopPath(env);
    if (cleanExe == null || desktopPath == null) {
      return false;
    }
    final typeOf = entityTypeOf ?? _defaultEntityType;
    try {
      if (typeOf(desktopPath) != FileSystemEntityType.file) {
        return false;
      }
      return File(desktopPath).readAsStringSync().contains('Exec="$cleanExe" %u');
    } on Object {
      return false;
    }
  }

  @override
  bool isDeepLinkRegistered(String exePath) => isLinuxDeepLinkRegistered(exePath);

  @override
  Future<bool> registerDeepLink(String exePath, {String scheme = 'rehlsw'}) =>
      registerLinuxDeepLink(scheme, exePath, userAction: isExplicitDeepLink);

  @override
  Future<bool> unregisterDeepLink(String exePath) =>
      unregisterLinuxDeepLink(exePath, userAction: isExplicitDeepLink);

  static bool _defaultIsExecutable(String path) {
    try {
      final f = File(path);
      if (!f.existsSync()) {
        return false;
      }
      if (Platform.isWindows) {
        return true;
      }
      return (f.statSync().mode & 0x49) != 0;
    } on FileSystemException {
      return false;
    }
  }

  /// Finds an executable named [name] on `PATH` or standard Linux bin directories: always an absolute path.
  static String? findInPath(
    String name, {
    Map<String, String>? environment,
    bool Function(String path)? isExecutable,
  }) {
    final check = isExecutable ?? _defaultIsExecutable;
    final env = environment ?? Platform.environment;
    final seen = <String>{};
    final dirs = <String>[
      for (final raw in (env['PATH'] ?? '').split(':'))
        if (raw.trim().startsWith('/')) _trimTrailingSlashes(raw.trim()),
      '/usr/bin',
      '/usr/local/bin',
    ];
    for (final dir in dirs) {
      if (!seen.add(dir)) {
        continue;
      }
      final candidate = dir == '/' ? '/$name' : '$dir/$name';
      if (check(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  /// Detects `zenity` first, falling back to `kdialog` when `zenity` is absent.
  static LinuxDialogTool? detectDialogTool({
    Map<String, String>? environment,
    bool Function(String path)? isExecutable,
  }) {
    if (findInPath('zenity', environment: environment, isExecutable: isExecutable) != null) {
      return LinuxDialogTool.zenity;
    }
    if (findInPath('kdialog', environment: environment, isExecutable: isExecutable) != null) {
      return LinuxDialogTool.kdialog;
    }
    return null;
  }

  static String _saveInitPath(String folder, String defaultName) {
    if (folder.isEmpty) {
      return defaultName;
    }
    final dir = folder.endsWith('/') ? folder : '$folder/';
    return defaultName.isEmpty ? dir : '$dir$defaultName';
  }

  static List<String> _splitFilterPatterns(String raw) {
    final out = <String>[];
    for (final token in raw.split(RegExp(r'[;\s]+'))) {
      final clean = token.replaceAll(_ctrlChar, '').trim();
      if (clean.isEmpty) {
        continue;
      }
      out.add(clean == '*.*' ? '*' : clean);
    }
    return out;
  }

  static String _cleanFilterLabel(String raw, {bool stripParens = false}) {
    var s = raw.replaceAll(_ctrlChar, '').replaceAll('|', ' ').trim();
    if (stripParens) {
      s = s.replaceFirst(_trailingParenGroup, '').trim();
    }
    return s;
  }

  /// Converts a Win32 null-delimited or plain file filter into `zenity --file-filter` values.
  static List<String> zenityFiltersFrom(String? filter) {
    if (filter == null || filter.isEmpty) {
      return const <String>[];
    }
    if (filter.contains('\u0000')) {
      final parts = filter.split('\u0000');
      final out = <String>[];
      for (var i = 0; i + 1 < parts.length; i += 2) {
        if (parts[i].isEmpty && parts[i + 1].isEmpty) {
          break;
        }
        final pats = _splitFilterPatterns(parts[i + 1]);
        if (pats.isEmpty) {
          continue;
        }
        final label = _cleanFilterLabel(parts[i], stripParens: true);
        final joined = pats.join(' ');
        out.add(label.isEmpty ? joined : '$label | $joined');
      }
      return out;
    }
    final clean = filter.replaceAll(_ctrlChar, '').trim();
    if (clean.isEmpty) {
      return const <String>[];
    }
    if (clean.contains('|')) {
      return <String>[clean];
    }
    final m = _kdialogFilterPattern.firstMatch(clean);
    if (m != null) {
      final label = _cleanFilterLabel(m.group(1)!);
      final pats = _splitFilterPatterns(m.group(2)!);
      if (pats.isNotEmpty) {
        final joined = pats.join(' ');
        return <String>[label.isEmpty ? joined : '$label | $joined'];
      }
    }
    final pats = _splitFilterPatterns(clean);
    return pats.isEmpty ? const <String>[] : <String>[pats.join(' ')];
  }

  /// Converts a Win32 null-delimited or plain file filter into a `kdialog` filter string.
  static String? kdialogFilterFrom(String? filter) {
    if (filter == null || filter.isEmpty) {
      return null;
    }
    if (filter.contains('\u0000')) {
      final parts = filter.split('\u0000');
      final out = <String>[];
      for (var i = 0; i + 1 < parts.length; i += 2) {
        if (parts[i].isEmpty && parts[i + 1].isEmpty) {
          break;
        }
        final pats = _splitFilterPatterns(parts[i + 1]);
        if (pats.isEmpty) {
          continue;
        }
        final label = _cleanFilterLabel(parts[i], stripParens: true);
        final joined = pats.join(' ');
        out.add(label.isEmpty ? joined : '$label ($joined)');
      }
      return out.isEmpty ? null : out.join('\n');
    }
    final out = <String>[];
    for (final rawLine in const LineSplitter().convert(filter)) {
      final clean = rawLine.replaceAll(_ctrlChar, '').trim();
      if (clean.isEmpty) {
        continue;
      }
      final bar = clean.indexOf('|');
      if (bar >= 0) {
        final label = _cleanFilterLabel(clean.substring(0, bar));
        final pats = _splitFilterPatterns(clean.substring(bar + 1));
        if (pats.isNotEmpty) {
          final joined = pats.join(' ');
          out.add(label.isEmpty ? joined : '$label ($joined)');
        }
      } else {
        out.add(clean);
      }
    }
    return out.isEmpty ? null : out.join('\n');
  }

  /// Builds `zenity` arguments for open-file selection.
  static List<String> zenityOpenArgs(String title, {String folder = '', String? fileFilter}) {
    final dir = folder.isEmpty ? '' : (folder.endsWith('/') ? folder : '$folder/');
    final filters = zenityFiltersFrom(fileFilter);
    return <String>[
      '--file-selection',
      '--title=$title',
      if (dir.isNotEmpty) '--filename=$dir',
      for (final f in filters) '--file-filter=$f',
    ];
  }

  /// Builds `zenity` arguments for save-file selection.
  static List<String> zenitySaveArgs(String title, {String folder = '', String defaultName = ''}) {
    final init = _saveInitPath(folder, defaultName);
    return <String>[
      '--file-selection',
      '--save',
      '--confirm-overwrite',
      '--title=$title',
      if (init.isNotEmpty) '--filename=$init',
    ];
  }

  /// Builds `zenity` arguments for directory selection.
  static List<String> zenityFolderArgs(String title) => <String>['--file-selection', '--directory', '--title=$title'];

  /// Builds `kdialog` arguments for open-file selection.
  static List<String> kdialogOpenArgs(String title, {String folder = '', String? filter}) {
    final kFilter = kdialogFilterFrom(filter);
    final hasFilter = kFilter != null && kFilter.isNotEmpty;
    final start = folder.isNotEmpty ? cliPath(folder) : (hasFilter ? '.' : '');
    return <String>[
      '--title',
      title,
      '--getopenfilename',
      if (start.isNotEmpty) start,
      if (hasFilter) kFilter,
    ];
  }

  /// Builds `kdialog` arguments for save-file selection.
  static List<String> kdialogSaveArgs(String title, {String folder = '', String defaultName = ''}) {
    final init = _saveInitPath(folder, defaultName);
    return <String>[
      '--title',
      title,
      '--getsavefilename',
      if (init.isNotEmpty) cliPath(init),
    ];
  }

  /// Builds `kdialog` arguments for directory selection.
  static List<String> kdialogFolderArgs(String title) => <String>['--title', title, '--getexistingdirectory'];

  static Future<ProcessResult> _defaultRunDialogProcess(
    String exe,
    List<String> args, {
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
  }) => Process.run(
    posixTool(exe),
    args,
    environment: environment,
    includeParentEnvironment: includeParentEnvironment,
    runInShell: false,
  );

  /// Runs the preferred Linux file dialog (`zenity` first, falling back to `kdialog`).
  /// Returns `null` on cancellation (non-zero exit), empty output, or missing tools.
  static Future<String?> runFileDialog({
    required List<String> zenityArgs,
    required List<String> kdialogArgs,
    LinuxDialogTool? tool,
    Map<String, String>? environment,
    bool? isLinux,
    bool Function(String path)? isExecutable,
    Future<ProcessResult> Function(String executable, List<String> arguments)? runProcess,
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      bool includeParentEnvironment,
    })? runProcessWithEnv,
  }) async {
    final childEnv = linuxChildProcessEnv(parentEnv: environment, isLinux: isLinux);
    final runner = runProcess ??
        (String exe, List<String> args) => (runProcessWithEnv ?? _defaultRunDialogProcess)(
          exe,
          args,
          environment: childEnv.environment,
          includeParentEnvironment: childEnv.includeParentEnvironment,
        );
    final chosen = tool ?? detectDialogTool(environment: environment, isExecutable: isExecutable);
    if (chosen == null) {
      return null;
    }
    // started from where it was found, which can be a folder only PATH names
    Future<String?> runOne(String name, List<String> args) async {
      final r = await runner(findInPath(name, environment: environment, isExecutable: isExecutable) ?? name, args);
      if (r.exitCode != 0) {
        return null;
      }
      final out = r.stdout is String ? (r.stdout as String).trim() : '';
      return out.isEmpty ? null : out;
    }

    if (chosen == LinuxDialogTool.zenity) {
      try {
        return await runOne('zenity', zenityArgs);
      } on ProcessException {
        try {
          return await runOne('kdialog', kdialogArgs);
        } on Object {
          return null;
        }
      } on Object {
        return null;
      }
    }
    try {
      return await runOne('kdialog', kdialogArgs);
    } on Object {
      return null;
    }
  }

  /// Extracts lowercase file extensions (without leading dot or wildcard) from a Win32 or Linux filter string.
  static List<String> extensionsFromFilter(String? filter) {
    final filters = zenityFiltersFrom(filter);
    if (filters.isEmpty) {
      return const <String>[];
    }
    final seen = <String>{};
    final out = <String>[];
    for (final entry in filters) {
      final bar = entry.indexOf('|');
      final pats = bar >= 0 ? entry.substring(bar + 1) : entry;
      for (final token in pats.split(RegExp(r'\s+'))) {
        final t = token.trim();
        if (!t.startsWith('*.') || t.length <= 2) {
          continue;
        }
        final ext = t.substring(2).toLowerCase();
        if (ext == '*' || ext.contains('*') || ext.contains('?')) {
          continue;
        }
        if (seen.add(ext)) {
          out.add(ext);
        }
      }
    }
    return out;
  }

  /// Optional native dialog override for tests.
  @visibleForTesting
  static Future<String?> Function({
    required String mode,
    required String title,
    String? initialDir,
    String? defaultName,
    List<String> extensions,
  })? debugNativeFileDialog;

  /// Tries the native GTK3 portal dialog on `rehlsw/window` first and falls back to `zenity`/`kdialog`
  /// only when the native channel is unavailable or does not implement `"fileDialog"`.
  static Future<String?> pickWithNativeFallback({
    required String mode,
    required String title,
    String? initialDir,
    String? defaultName,
    List<String> extensions = const <String>[],
    required List<String> zenityArgs,
    required List<String> kdialogArgs,
    Future<String?> Function({
      required String mode,
      required String title,
      String? initialDir,
      String? defaultName,
      List<String> extensions,
    })? nativeDialog,
    Future<String?> Function()? fallbackDialog,
  }) async {
    final native = nativeDialog ?? debugNativeFileDialog ?? DesktopPlatform.nativeFileDialog;
    if (native == null) {
      if (fallbackDialog != null) {
        return fallbackDialog();
      }
      return runFileDialog(
        zenityArgs: zenityArgs,
        kdialogArgs: kdialogArgs,
      );
    }
    try {
      return await native(
        mode: mode,
        title: title,
        initialDir: initialDir,
        defaultName: defaultName,
        extensions: extensions,
      );
    } on NativeFileDialogUnsupported {
      if (fallbackDialog != null) {
        return fallbackDialog();
      }
      return runFileDialog(
        zenityArgs: zenityArgs,
        kdialogArgs: kdialogArgs,
      );
    }
  }

  @override
  Future<String?> pickExe(String title) => pickWithNativeFallback(
    mode: 'open',
    title: title,
    zenityArgs: zenityOpenArgs(title),
    kdialogArgs: kdialogOpenArgs(title),
  );

  @override
  Future<String?> pickOpenFile(String title, {String folder = '', String? filter}) => pickWithNativeFallback(
    mode: 'open',
    title: title,
    initialDir: folder.isEmpty ? null : folder,
    extensions: extensionsFromFilter(filter),
    zenityArgs: zenityOpenArgs(title, folder: folder, fileFilter: filter),
    kdialogArgs: kdialogOpenArgs(title, folder: folder, filter: filter),
  );

  @override
  Future<String?> pickSaveFile(String title, {String folder = '', String defaultName = ''}) => pickWithNativeFallback(
    mode: 'save',
    title: title,
    initialDir: folder.isEmpty ? null : folder,
    defaultName: defaultName.isEmpty ? null : defaultName,
    zenityArgs: zenitySaveArgs(title, folder: folder, defaultName: defaultName),
    kdialogArgs: kdialogSaveArgs(title, folder: folder, defaultName: defaultName),
  );

  @override
  Future<String?> pickImage(String title) => pickWithNativeFallback(
    mode: 'open',
    title: title,
    extensions: const <String>['png', 'jpg', 'jpeg', 'bmp', 'ico', 'webp'],
    zenityArgs: zenityOpenArgs(title, fileFilter: _zenityImageFilter),
    kdialogArgs: kdialogOpenArgs(title, filter: _kdialogImageFilter),
  );

  @override
  Future<String?> pickFolder(String title) => pickWithNativeFallback(
    mode: 'folder',
    title: title,
    zenityArgs: zenityFolderArgs(title),
    kdialogArgs: kdialogFolderArgs(title),
  );

  /// Walks [path] up to its nearest existing directory (bounded to 64 levels).
  static String? existingDirFor(
    String path, {
    Directory Function(String) dirOf = Directory.new,
    File Function(String) fileOf = File.new,
  }) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    try {
      final asDir = dirOf(trimmed);
      if (asDir.existsSync()) {
        return asDir.path;
      }
      var cur = dirOf(fileOf(trimmed).parent.path);
      for (var i = 0; i < 64; i++) {
        if (cur.existsSync()) {
          return cur.path;
        }
        final parent = cur.parent;
        if (parent.path == cur.path) {
          return null;
        }
        cur = parent;
      }
      return cur.existsSync() ? cur.path : null;
    } on Object {
      return null;
    }
  }

  /// Parses POSIX `df -Pk` stdout and returns available bytes (`available_1024_blocks * 1024`).
  static int? parseDfPkOutput(String output) {
    final lines = const LineSplitter().convert(output);
    var skippedHeader = false;
    for (final raw in lines) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        continue;
      }
      if (!skippedHeader) {
        skippedHeader = true;
        continue;
      }
      final m = _dfPkRow.firstMatch(line);
      if (m == null) {
        continue;
      }
      final avail = int.tryParse(m.group(3)!);
      if (avail == null) {
        return null;
      }
      if (avail <= 0) {
        return 0;
      }
      if (avail > _maxDfBlocks) {
        return null;
      }
      return avail * 1024;
    }
    return null;
  }

  /// Returns free bytes for [path] using `df -Pk`, walking up to an existing parent directory if needed.
  static int? freeBytesOf(
    String path, {
    Directory Function(String) dirOf = Directory.new,
    File Function(String) fileOf = File.new,
    ProcessResult Function(String executable, List<String> arguments)? runSync,
  }) {
    final dir = existingDirFor(path, dirOf: dirOf, fileOf: fileOf);
    if (dir == null) {
      return null;
    }
    try {
      final runner = runSync ??
          (String exe, List<String> args) => Process.runSync(
            posixTool(exe, candidates: const <String>['/bin/df', '/usr/bin/df']),
            args,
            runInShell: false,
          );
      final r = runner('df', <String>['-Pk', '--', cliPath(dir)]);
      if (r.exitCode != 0) {
        return null;
      }
      final out = r.stdout is String ? r.stdout as String : '';
      return parseDfPkOutput(out);
    } on Object {
      return null;
    }
  }

  @override
  int? freeBytes(String path) => freeBytesOf(path);

  static String? _queryXdgDesktopDir() {
    try {
      final r = Process.runSync(
        posixTool('xdg-user-dir', candidates: const <String>['/usr/bin/xdg-user-dir', '/bin/xdg-user-dir']),
        const <String>['DESKTOP'],
        runInShell: false,
      );
      if (r.exitCode != 0) {
        return null;
      }
      final out = r.stdout is String ? (r.stdout as String).trim() : '';
      return out.isEmpty ? null : out;
    } on Object {
      return null;
    }
  }

  /// Resolves the Linux desktop directory via [queryXdgDesktop] (`xdg-user-dir DESKTOP`) with fallback to `$HOME/Desktop`.
  static String? resolveDesktopDir({
    required String? home,
    required Directory Function(String) dirOf,
    String? Function()? queryXdgDesktop,
  }) {
    final xdg = queryXdgDesktop?.call()?.trim();
    if (xdg != null && xdg.isNotEmpty && !xdg.codeUnits.any((u) => u < 0x20 || u == 0x7F)) {
      final normXdg = _trimTrailingSlashes(xdg);
      final normHome = (home != null && home.trim().isNotEmpty) ? _trimTrailingSlashes(home.trim()) : null;
      if (normHome == null || normXdg != normHome) {
        try {
          final d = dirOf(normXdg);
          if (d.existsSync()) {
            return d.path;
          }
        } on Object {
          // fall back to HOME/Desktop
        }
      }
    }
    return desktopDirOf(home, dirOf);
  }

  @override
  String? desktopDir() {
    if (_desktopDirCached) {
      return _cachedDesktopDir;
    }
    _cachedDesktopDir = resolveDesktopDir(
      home: Platform.environment['HOME'],
      dirOf: Directory.new,
      queryXdgDesktop: _queryXdgDesktopDir,
    );
    _desktopDirCached = true;
    return _cachedDesktopDir;
  }

  static String? desktopDirOf(String? home, Directory Function(String) dirOf) {
    if (home == null || home.isEmpty) {
      return null;
    }
    final d = dirOf('$home/Desktop');
    return d.existsSync() ? d.path : null;
  }

  @override
  List<int>? itemIdList(String path) => null;

  /// Builds `dbus-send` arguments for `org.freedesktop.FileManager1.ShowItems`.
  /// Percent-encodes commas because `dbus-send` splits `array:string:` elements on literal `,`.
  static List<String>? dbusRevealFileArgs(String canonicalPath) {
    if (!isSafeLocalDesktopPath(canonicalPath, windows: false) || !canonicalPath.startsWith('/')) {
      return null;
    }
    final uri = Uri.file(canonicalPath, windows: false).toString().replaceAll(',', '%2C');
    return <String>[
      '--session',
      '--dest=org.freedesktop.FileManager1',
      '--type=method_call',
      '--print-reply',
      '--reply-timeout=2000',
      '/org/freedesktop/FileManager1',
      'org.freedesktop.FileManager1.ShowItems',
      'array:string:$uri',
      'string:',
    ];
  }

  /// Builds safe `xdg-open` arguments for a local path (`xdg-open` does not accept `--`, so leading `-` gets `./`).
  static List<String>? xdgOpenPathArgs(String canonicalPath) {
    if (!isSafeLocalDesktopPath(canonicalPath, windows: false)) {
      return null;
    }
    return <String>[cliPath(canonicalPath)];
  }

  /// Reveals [filePath] on Linux via `org.freedesktop.FileManager1.ShowItems` (`dbus-send`),
  /// falling back to `xdg-open` on the canonical directory if D-Bus is unavailable or returns an error.
  static Future<bool> revealFileWith(
    String filePath, {
    Map<String, String>? environment,
    bool? isLinux,
    FileSystemEntityType Function(String path)? entityTypeOf,
    String Function(String path)? resolveSymlinks,
    bool Function(String path)? fileExists,
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      bool includeParentEnvironment,
    })? runProcess,
    Future<void> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      bool includeParentEnvironment,
    })? startProcess,
  }) async {
    final canonical = resolveExistingDesktopPath(
      filePath,
      allowFile: true,
      allowDirectory: true,
      windows: false,
      entityTypeOf: entityTypeOf,
      resolveSymlinks: resolveSymlinks,
    );
    if (canonical == null) {
      return false;
    }
    final childEnv = linuxChildProcessEnv(parentEnv: environment, isLinux: isLinux);
    final checkExists = fileExists ?? (String p) => File(p).existsSync();
    String? dbusSend;
    for (final cand in const <String>['/usr/bin/dbus-send', '/bin/dbus-send']) {
      if (checkExists(cand)) {
        dbusSend = cand;
        break;
      }
    }
    final dbusArgs = dbusSend != null ? dbusRevealFileArgs(canonical) : null;
    if (dbusSend != null && dbusArgs != null) {
      try {
        final runner = runProcess ??
            (
              String exe,
              List<String> args, {
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
            }) => Process.run(
              exe,
              args,
              environment: environment,
              includeParentEnvironment: includeParentEnvironment,
              runInShell: false,
            );
        final res = await runner(
          dbusSend,
          dbusArgs,
          environment: childEnv.environment,
          includeParentEnvironment: childEnv.includeParentEnvironment,
        ).timeout(const Duration(seconds: 3));
        if (res.exitCode == 0) {
          return true;
        }
      } on Object {
        // fall through to xdg-open on the containing folder
      }
    }
    final bool isDir = entityTypeOf != null ? entityTypeOf(canonical) == FileSystemEntityType.directory : Directory(canonical).existsSync();
    final rawDir = isDir ? canonical : File(canonical).parent.path;
    final targetDir = resolveExistingDesktopPath(
      rawDir,
      allowFile: false,
      allowDirectory: true,
      windows: false,
      entityTypeOf: entityTypeOf,
      resolveSymlinks: resolveSymlinks,
    );
    if (targetDir == null) {
      return false;
    }
    final openArgs = xdgOpenPathArgs(targetDir);
    if (openArgs == null) {
      return false;
    }
    final xdgOpen = posixTool('xdg-open', candidates: const <String>['/usr/bin/xdg-open', '/bin/xdg-open'], exists: checkExists);
    try {
      final starter = startProcess ??
          (
            String exe,
            List<String> args, {
            Map<String, String>? environment,
            bool includeParentEnvironment = true,
          }) async {
            await Process.start(
              exe,
              args,
              environment: environment,
              includeParentEnvironment: includeParentEnvironment,
              runInShell: false,
              mode: ProcessStartMode.detached,
            );
          };
      await starter(
        xdgOpen,
        openArgs,
        environment: childEnv.environment,
        includeParentEnvironment: childEnv.includeParentEnvironment,
      );
      return true;
    } on Object {
      return false;
    }
  }

  @override
  void openFolder(String path) {
    final canonical = resolveExistingDesktopPath(path, allowFile: false, allowDirectory: true, windows: false);
    if (canonical == null) {
      return;
    }
    final args = xdgOpenPathArgs(canonical);
    if (args == null) {
      return;
    }
    final childEnv = linuxChildProcessEnv();
    unawaited(
      Process.start(
        posixTool('xdg-open', candidates: const <String>['/usr/bin/xdg-open', '/bin/xdg-open']),
        args,
        environment: childEnv.environment,
        includeParentEnvironment: childEnv.includeParentEnvironment,
        runInShell: false,
        mode: ProcessStartMode.detached,
      ).then<void>((_) {}, onError: (_) {}),
    );
  }

  @override
  void revealFile(String filePath) {
    unawaited(revealFileWith(filePath).then<void>((_) {}, onError: (_) {}));
  }

  @override
  void openHttpsUrl(String url) {
    if (isSafeHttpsUrl(url)) {
      final childEnv = linuxChildProcessEnv();
      unawaited(
        Process.start(
          posixTool('xdg-open', candidates: const <String>['/usr/bin/xdg-open', '/bin/xdg-open']),
          <String>[url],
          environment: childEnv.environment,
          includeParentEnvironment: childEnv.includeParentEnvironment,
          runInShell: false,
          mode: ProcessStartMode.detached,
        ).then<void>((_) {}, onError: (_) {}),
      );
    }
  }

  @override
  JobObject? jobFor(int pid) => null;

  @override
  Set<String> runningNames() => readProcComm(Directory('/proc'));

  @override
  bool? isSteamAppRunning(int appId, {String exePath = '', String modFolder = ''}) =>
      isLinuxSteamAppRunning(Directory('/proc'), appId, exePath: exePath, modFolder: modFolder);

  static const Set<String> _steamHelperComms = <String>{
    'reaper',
    'steam',
    'steamwebhelper',
    'steam-launch-wr',
    'srt-bwrap',
    'bwrap',
    'pv-adverb',
    'pressure-vessel',
    'crashpad_handler',
    'crashpad_handle',
    'fossilize_replay',
    'fossilize_repla',
    'gamemoderun',
    'gamescope',
    'wineserver',
    'wine',
    'wine64',
    'wine-preloader',
    'wine64-preloade',
    'wineboot.exe',
    'rundll32.exe',
    'services.exe',
    'winedevice.exe',
    'plugplay.exe',
    'svchost.exe',
    'rpcss.exe',
    'explorer.exe',
    'tabtip.exe',
    'conhost.exe',
    'start.exe',
    'sh',
    'bash',
    'dash',
    'python',
    'python3',
    'proton',
  };

  static const Set<String> _genericExeDirs = <String>{
    'bin',
    'bin64',
    'bin32',
    'win64',
    'win32',
    'x64',
    'x86',
    'linux',
    'linux64',
    'linuxsteamrt64',
    'game',
    'binaries',
    'system',
    'release',
  };

  static bool _isSteamHelperComm(String lowComm) =>
      _steamHelperComms.contains(lowComm) || lowComm.startsWith('steam-runtime-');

  /// True when [name] is a shared engine or wrapper process name that must never match without AppID or cmdline verification.
  static bool isSharedSourceExeName(String name) {
    final base = name.trim().replaceAll(r'\', '/').split('/').last.toLowerCase();
    if (base.isEmpty) return false;
    final stem = base.endsWith('.exe') ? base.substring(0, base.length - 4) : base;
    return sharedSteamProcessNames.contains(base) || sharedSteamProcessNames.contains(stem);
  }

  static bool _isGoldSrcSharedComm(String lowComm) =>
      lowComm == 'hl' || lowComm == 'hl.exe' || lowComm == 'hl_linux';

  static List<int>? _readBoundedProcBytes(File file, int maxBytes) {
    RandomAccessFile? raf;
    try {
      raf = file.openSync();
      return raf.readSync(maxBytes);
    } on FileSystemException {
      return null;
    } finally {
      try {
        raf?.closeSync();
      } on FileSystemException {
        // best effort close
      }
    }
  }

  static bool? _environMatchesSteamApp(String pidPath, int appId) {
    final bytes = _readBoundedProcBytes(File('$pidPath/environ'), 65536);
    if (bytes == null || bytes.isEmpty) {
      return null;
    }
    final text = const Utf8Decoder(allowMalformed: true).convert(bytes);
    final want = '$appId';
    var sawOther = false;
    for (final entry in text.split('\u0000')) {
      final eq = entry.indexOf('=');
      if (eq <= 0) continue;
      final k = entry.substring(0, eq);
      if (k != 'SteamAppId' && k != 'SteamGameId') continue;
      final v = entry.substring(eq + 1).trim();
      if (v == want) {
        return true;
      }
      if (v.isNotEmpty) {
        sawOther = true;
      }
    }
    return sawOther ? false : null;
  }

  static bool _cmdlineMatchesApp(
    String pidPath, {
    required String modFolder,
    required String exePath,
    required String installDir,
    bool isGoldSrcShared = false,
  }) {
    final bytes = _readBoundedProcBytes(File('$pidPath/cmdline'), 16384);
    if (bytes == null || bytes.isEmpty) {
      return false;
    }
    final raw = const Utf8Decoder(allowMalformed: true).convert(bytes);
    final args = raw.split('\u0000').where((s) => s.isNotEmpty).toList();
    if (args.isEmpty) {
      return false;
    }
    final wantMod = modFolder.trim().toLowerCase();
    String? cmdMod;
    for (var i = 0; i + 1 < args.length; i++) {
      if (args[i].toLowerCase() == '-game') {
        cmdMod = args[i + 1].trim().toLowerCase();
      }
    }
    if (cmdMod != null && cmdMod.isNotEmpty) {
      if (wantMod.isNotEmpty) {
        return cmdMod == wantMod;
      }
    } else if (isGoldSrcShared && wantMod.isNotEmpty && wantMod != 'valve') {
      // Bare hl_linux / hl.exe without -game runs vanilla Half-Life (valve), never a mod AppID.
      return false;
    }
    final joined = args.join(' ').replaceAll(r'\', '/').toLowerCase();
    final normExe = exePath.trim().replaceAll(r'\', '/').toLowerCase();
    if (normExe.isNotEmpty && normExe.contains('/')) {
      if (joined.contains(normExe)) {
        return true;
      }
      const commonMarker = '/steamapps/common/';
      final idx = normExe.indexOf(commonMarker);
      if (idx >= 0) {
        final rest = normExe.substring(idx + commonMarker.length);
        final slash = rest.indexOf('/');
        final gameDir = slash > 0 ? rest.substring(0, slash) : rest;
        if (gameDir.isNotEmpty && !_genericExeDirs.contains(gameDir)) {
          if (joined.contains('$commonMarker$gameDir/')) {
            return true;
          }
        }
      }
    }
    final wantDir = installDir.trim().replaceAll(r'\', '/').toLowerCase().replaceAll(RegExp(r'^/+|/+$'), '');
    if (wantDir.isNotEmpty && !_genericExeDirs.contains(wantDir)) {
      if (joined.contains('/$wantDir/') || joined.endsWith('/$wantDir')) {
        return true;
      }
    }
    return false;
  }

  /// Exact Linux per-AppID running check over `/proc`: handles 15-char `/proc/<pid>/comm` truncation and
  /// disambiguates shared GoldSrc/Source (`hl_linux`, `hl.exe`, `hl2_linux`, `hl2.exe`) processes via
  /// `/proc/<pid>/environ` (`SteamAppId=`) or `cmdline`.
  static bool? isLinuxSteamAppRunning(
    Directory proc,
    int appId, {
    String exePath = '',
    String modFolder = '',
    String installDir = '',
    @visibleForTesting int maxPids = 4096,
  }) {
    if (appId <= 0) {
      return false;
    }
    if (!proc.existsSync()) {
      return null;
    }
    final List<FileSystemEntity> entries;
    try {
      entries = proc.listSync(followLinks: false);
    } on FileSystemException {
      return null;
    }
    final effectiveMod = modFolder.trim().isNotEmpty ? modFolder.trim() : (ownBaseModBySteamApp[appId] ?? '');
    var effectiveDir = installDir.trim();
    if (effectiveDir.isEmpty && exePath.trim().isNotEmpty) {
      final normExe = exePath.trim().replaceAll(r'\', '/');
      final lowerExe = normExe.toLowerCase();
      const commonMarker = '/steamapps/common/';
      final idx = lowerExe.indexOf(commonMarker);
      if (idx >= 0) {
        final rest = normExe.substring(idx + commonMarker.length);
        final slash = rest.indexOf('/');
        final cand = slash > 0 ? rest.substring(0, slash) : rest;
        if (cand.isNotEmpty && !_genericExeDirs.contains(cand.toLowerCase())) {
          effectiveDir = cand;
        }
      } else {
        final segs = normExe.split('/').where((s) => s.isNotEmpty).toList();
        if (segs.length >= 2) {
          final parent = segs[segs.length - 2];
          if (!_genericExeDirs.contains(parent.toLowerCase())) {
            effectiveDir = parent;
          }
        }
      }
    }
    final hasExePath = exePath.trim().isNotEmpty;
    final hasUniqueExe = hasExePath && !isSharedSourceExeName(exePath);
    var pidCount = 0;
    var hitCap = false;
    for (final e in entries) {
      final seg = e.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
      if (int.tryParse(seg) == null) {
        continue;
      }
      if (++pidCount > maxPids) {
        hitCap = true;
        break;
      }
      final String comm;
      try {
        final f = File('${e.path}/comm');
        if (!f.existsSync()) continue;
        comm = f.readAsStringSync().trim();
      } on FileSystemException {
        continue;
      }
      if (comm.isEmpty) {
        continue;
      }
      final lowComm = comm.toLowerCase();
      if (_isSteamHelperComm(lowComm)) {
        continue;
      }
      if (hasUniqueExe) {
        if (!matchesProcessName(lowComm, exePath)) {
          continue;
        }
        final envMatch = _environMatchesSteamApp(e.path, appId);
        if (envMatch != false) {
          return true;
        }
        continue;
      }
      if (isSharedSourceExeName(lowComm)) {
        final envMatch = _environMatchesSteamApp(e.path, appId);
        if (envMatch == true) {
          return true;
        }
        if (envMatch == false) {
          continue;
        }
        if (_cmdlineMatchesApp(
          e.path,
          modFolder: effectiveMod,
          exePath: exePath,
          installDir: effectiveDir,
          isGoldSrcShared: _isGoldSrcSharedComm(lowComm),
        )) {
          return true;
        }
        continue;
      }
      if (!hasExePath) {
        final envMatch = _environMatchesSteamApp(e.path, appId);
        if (envMatch == true) {
          return true;
        }
      }
    }
    return hitCap ? null : false;
  }

  static const int _maxFcListBytes = 2 * 1024 * 1024;

  /// Runs `fc-list : family` with bounded stdout reading and SIGKILL on timeout so the child is never orphaned.
  static Future<List<String>> queryFcListFonts({
    Future<Process> Function(String executable, List<String> arguments)? startProcess,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    Process? proc;
    try {
      final starter = startProcess ??
          (String exe, List<String> args) => Process.start(exe, args, runInShell: false);
      proc = await starter(
        posixTool('fc-list', candidates: const <String>['/usr/bin/fc-list', '/bin/fc-list']),
        const <String>[':', 'family'],
      );
      unawaited(proc.stderr.drain<void>().catchError((Object _) {}));
      final buf = BytesBuilder(copy: false);
      var total = 0;
      final stdoutDone = proc.stdout
          .forEach((chunk) {
            if (total >= _maxFcListBytes) {
              return;
            }
            final take = _maxFcListBytes - total;
            if (chunk.length <= take) {
              buf.add(chunk);
              total += chunk.length;
            } else {
              buf.add(chunk.sublist(0, take));
              total = _maxFcListBytes;
            }
          })
          .then<void>((_) {}, onError: (Object _) {});
      final code = await proc.exitCode.timeout(timeout);
      await stdoutDone.timeout(const Duration(milliseconds: 500), onTimeout: () {});
      if (code != 0) {
        return const <String>[];
      }
      final text = const Utf8Decoder(allowMalformed: true).convert(buf.takeBytes());
      return <String>[
        for (final line in const LineSplitter().convert(text).take(20000))
          for (final f in line.split(',').take(8)) f,
      ];
    } on TimeoutException {
      proc?.kill(ProcessSignal.sigkill);
      return const <String>[];
    } on Object {
      proc?.kill(ProcessSignal.sigkill);
      return const <String>[];
    }
  }

  @override
  Future<List<String>> fontFamilies() => Zone.root.run(queryFcListFonts);

  /// Reads up to 4096 numeric `/proc/<pid>/comm` entries on Linux (bounded, never throws).
  static Set<String> readProcComm(Directory proc) {
    final out = <String>{};
    if (!proc.existsSync()) {
      return out;
    }
    final List<FileSystemEntity> entries;
    try {
      entries = proc.listSync(followLinks: false);
    } on FileSystemException {
      return out;
    }
    var pidCount = 0;
    for (final e in entries) {
      final seg = e.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
      if (int.tryParse(seg) == null) {
        continue;
      }
      if (++pidCount > 4096) {
        break;
      }
      try {
        final f = File('${e.path}/comm');
        if (f.existsSync()) {
          final name = f.readAsStringSync().trim();
          if (name.isNotEmpty) {
            out.add(name);
          }
        }
      } on FileSystemException {
        // process vanished or permission denied during scan
      }
    }
    return out;
  }
}
