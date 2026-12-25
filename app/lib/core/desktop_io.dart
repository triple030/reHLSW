import 'dart:async';
import 'dart:convert' show LineSplitter, Utf8Decoder;
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data' show BytesBuilder;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:rehlsw_core/io.dart' show windowsTool;
import 'package:rehlsw_core/rehlsw_core.dart' show JobObject;

import '../ui/window/native_window.dart' show NativeFileDialogUnsupported, NativeWindow;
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

  @override
  Future<void> registerDeepLink(String exePath) => Win32.registerScheme(exePath, userAction: isExplicitDeepLink);

  @override
  Future<void> unregisterDeepLink(String exePath) => Win32.unregisterScheme(exePath, userAction: isExplicitDeepLink);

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

  static void _winShellOpenHttps(String url) {
    final shell = DynamicLibrary.open('shell32.dll');
    final open = shell.lookupFunction<
        IntPtr Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Int32),
        int Function(int, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, int)>('ShellExecuteW');
    final verb = 'open'.toNativeUtf16();
    final target = url.toNativeUtf16();
    try {
      open(0, verb, target, nullptr, nullptr, 1); // SW_SHOWNORMAL
    } finally {
      calloc
        ..free(verb)
        ..free(target);
    }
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
    if (path.isNotEmpty && Directory(path).existsSync()) {
      unawaited(Process.start(systemTool('explorer.exe'), <String>[cliPath(path)]).then<void>((_) {}, onError: (_) {}));
    }
  }

  @override
  void revealFile(String filePath) {
    if (filePath.isNotEmpty && File(filePath).existsSync()) {
      unawaited(Process.start(systemTool('explorer.exe'), <String>['/select,', filePath]).then<void>((_) {}, onError: (_) {}));
    }
  }

  @override
  void openHttpsUrl(String url) {
    if (isSafeHttpsUrl(url)) {
      unawaited(Isolate.run(() => _runWinComDialog(() => _winShellOpenHttps(url))).then<void>((_) {}, onError: (_) {}));
    }
  }

  @override
  JobObject? jobFor(int pid) => Win32.jobFor(pid);

  @override
  Set<String> runningNames() => Win32.runningNames();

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
    try {
      final file = File(desktopPath);
      file.parent.createSync(recursive: true);
      final targetType = typeOf(desktopPath);
      if (targetType == FileSystemEntityType.link || targetType == FileSystemEntityType.directory) {
        return false;
      }
      final needsWrite = targetType != FileSystemEntityType.file || file.readAsStringSync() != content;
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
      return res.exitCode == 0;
    } on Object {
      try {
        if (tmpFile != null && tmpFile.existsSync()) {
          tmpFile.deleteSync();
        }
      } on Object {
        // best effort cleanup
      }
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

  @override
  Future<void> registerDeepLink(String exePath, {String scheme = 'rehlsw'}) async {
    await registerLinuxDeepLink(scheme, exePath, userAction: isExplicitDeepLink);
  }

  @override
  Future<void> unregisterDeepLink(String exePath) async {
    await unregisterLinuxDeepLink(exePath, userAction: isExplicitDeepLink);
  }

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
    final native = nativeDialog ?? debugNativeFileDialog ?? NativeWindow.instance.fileDialog;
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
      final r = runner('df', <String>['-Pk', cliPath(dir)]);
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

  @override
  void openFolder(String path) {
    if (path.isNotEmpty && Directory(path).existsSync()) {
      final childEnv = linuxChildProcessEnv();
      unawaited(
        Process.start(
          posixTool('xdg-open', candidates: const <String>['/usr/bin/xdg-open', '/bin/xdg-open']),
          <String>[cliPath(path)],
          environment: childEnv.environment,
          includeParentEnvironment: childEnv.includeParentEnvironment,
          mode: ProcessStartMode.detached,
        ).then<void>((_) {}, onError: (_) {}),
      );
    }
  }

  @override
  void revealFile(String filePath) {
    if (filePath.isNotEmpty && File(filePath).existsSync()) {
      openFolder(File(filePath).parent.path);
    }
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
          mode: ProcessStartMode.detached,
        ).then<void>((_) {}, onError: (_) {}),
      );
    }
  }

  @override
  JobObject? jobFor(int pid) => null;

  @override
  Set<String> runningNames() => readProcComm(Directory('/proc'));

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
    var seen = 0;
    for (final e in entries) {
      if (++seen > 4096) {
        break;
      }
      final seg = e.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
      if (int.tryParse(seg) == null) {
        continue;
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
