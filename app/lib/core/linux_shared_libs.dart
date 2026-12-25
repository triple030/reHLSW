import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Maximum number of missing library names shown verbatim in a user-facing error message.
const int maxShownMissingLibs = 5;

/// Default timeout for running `ldd` pre-launch inspection on Linux ELF binaries.
const Duration defaultLddTimeout = Duration(seconds: 2);

/// Result of invoking `ldd` on a binary.
class LddOutput {
  const LddOutput({required this.exitCode, required this.stdout, this.stderr = ''});

  final int exitCode;
  final String stdout;
  final String stderr;
}

typedef BinaryHeaderReader = List<int>? Function(String path);

typedef LddProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool includeParentEnvironment,
  bool runInShell,
  ProcessStartMode mode,
});

typedef LddRunner = Future<LddOutput?> Function(
  String binaryPath, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool includeParentEnvironment,
  Duration timeout,
});

/// Returns true when [header] begins with the 4-byte ELF magic (`\x7fELF`).
bool isElfMagic(List<int> header) =>
    header.length >= 4 && header[0] == 0x7F && header[1] == 0x45 && header[2] == 0x4C && header[3] == 0x46;

/// Returns true when [header] has an AppImage Type 1 or Type 2 ELF signature at offset 8 (`AI\x01` / `AI\x02`).
bool isAppImageHeader(List<int> header) =>
    isElfMagic(header) &&
    header.length >= 11 &&
    header[8] == 0x41 &&
    header[9] == 0x49 &&
    (header[10] == 0x01 || header[10] == 0x02);

/// Returns true when [path] points to a Windows binary, script, AppImage, or compatibility wrapper
/// that should not be inspected with `ldd`.
bool isSkippedNonNativePath(String path) {
  final trimmed = path.trim();
  if (trimmed.isEmpty) {
    return true;
  }
  final norm = trimmed.replaceAll(r'\', '/');
  final slash = norm.lastIndexOf('/');
  final base = (slash >= 0 ? norm.substring(slash + 1) : norm).toLowerCase();
  if (base == 'wine' || base == 'wine64' || base == 'umu-run' || base == 'proton') {
    return true;
  }
  for (final ext in const <String>['.exe', '.appimage', '.sh', '.bash', '.py', '.pl', '.bat', '.cmd', '.msi']) {
    if (base.endsWith(ext)) {
      return true;
    }
  }
  return false;
}

/// Returns true when [path] and its leading [header] bytes represent a native Linux ELF binary
/// suitable for `ldd` inspection (excluding scripts, AppImages, and Proton/Wine wrappers).
bool isInspectableNativeElf(String path, List<int>? header) {
  if (isSkippedNonNativePath(path) || header == null) {
    return false;
  }
  return isElfMagic(header) && !isAppImageHeader(header);
}

bool _isVirtualDso(String name) {
  final low = name.toLowerCase();
  return low.startsWith('linux-vdso') || low.startsWith('linux-gate');
}

final RegExp _lddNotFoundRx = RegExp(r'^\s*([^\s=>]+)\s*=>\s*not found(?:\s|$)', caseSensitive: false);

/// Parses `ldd` output and returns the unique missing shared library names in order of appearance.
/// Ignores resolved libraries, `linux-vdso`, `linux-gate`, and static/non-dynamic notices.
List<String> parseLddMissingLibs(String output) {
  if (output.isEmpty) {
    return const <String>[];
  }
  final found = <String>[];
  final seen = <String>{};
  for (final rawLine in output.split(RegExp(r'\r?\n'))) {
    final m = _lddNotFoundRx.firstMatch(rawLine);
    if (m == null) {
      continue;
    }
    final lib = m.group(1)!.trim();
    if (lib.isEmpty || _isVirtualDso(lib)) {
      continue;
    }
    if (seen.add(lib)) {
      found.add(lib);
    }
  }
  return found;
}

final RegExp _glibcMissingLibRx = RegExp(
  r'error while loading shared libraries:\s*([^:\r\n]+?)\s*:\s*cannot open shared object file',
  caseSensitive: false,
);

final RegExp _muslMissingLibRx = RegExp(
  r'Error loading shared library\s+([^:\r\n]+?)\s*:\s*(?:No such file or directory|cannot open)',
  caseSensitive: false,
);

/// Parses process stderr for Linux dynamic linker missing shared library errors
/// (e.g. `error while loading shared libraries: libSDL2_image-2.0.so.0: cannot open shared object file`).
List<String> parseMissingSharedLibsFromStderr(String stderr) {
  if (stderr.isEmpty) {
    return const <String>[];
  }
  final found = <String>[];
  final seen = <String>{};
  void take(RegExp rx) {
    for (final m in rx.allMatches(stderr)) {
      final lib = m.group(1)!.trim();
      if (lib.isEmpty || _isVirtualDso(lib)) {
        continue;
      }
      if (seen.add(lib)) {
        found.add(lib);
      }
    }
  }

  take(_glibcMissingLibRx);
  take(_muslMissingLibRx);
  return found;
}

/// Formats a plain-language UI error message naming the exact missing shared library/libraries,
/// with an optional hint to use Proton with the Windows build when applicable.
String formatMissingSharedLibsError(
  List<String> missingLibs, {
  bool protonAvailable = false,
  bool hasWindowsBuild = false,
}) {
  final unique = <String>[];
  final seen = <String>{};
  for (final raw in missingLibs) {
    final lib = raw.trim();
    if (lib.isNotEmpty && seen.add(lib)) {
      unique.add(lib);
    }
  }
  if (unique.isEmpty) {
    return '';
  }
  final shown = unique.length <= maxShownMissingLibs
      ? unique.join(', ')
      : '${unique.take(maxShownMissingLibs).join(', ')} (and ${unique.length - maxShownMissingLibs} more)';
  final single = unique.length == 1;
  final head = single
      ? 'Cannot start game: missing shared library $shown.'
      : 'Cannot start game: missing shared libraries $shown.';
  final pkgHint = single
      ? 'Install the system package that provides this library'
      : 'Install the system packages that provide these libraries';
  if (protonAvailable || hasWindowsBuild) {
    return '$head $pkgHint, or use Proton with the Windows build.';
  }
  return '$head $pkgHint.';
}

/// Pre-launch Linux ELF shared library inspector backed by `ldd`.
class LinuxSharedLibCheck {
  const LinuxSharedLibCheck({
    required this.runLdd,
    this.readHeader = defaultReadBinaryHeader,
    this.timeout = defaultLddTimeout,
  });

  final BinaryHeaderReader readHeader;
  final LddRunner runLdd;
  final Duration timeout;

  /// Inspects [binaryPath] for missing shared libraries via `ldd` if it is a native ELF binary.
  /// Returns an empty list for non-ELF scripts, AppImages, Wine/Proton wrappers, static binaries,
  /// or if `ldd` is unavailable or times out.
  Future<List<String>> findMissingLibs(
    String binaryPath, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
  }) async {
    if (isSkippedNonNativePath(binaryPath)) {
      return const <String>[];
    }
    final header = readHeader(binaryPath);
    if (!isInspectableNativeElf(binaryPath, header)) {
      return const <String>[];
    }
    final out = await runLdd(
      binaryPath,
      workingDirectory: workingDirectory,
      environment: environment,
      includeParentEnvironment: includeParentEnvironment,
      timeout: timeout,
    );
    if (out == null) {
      return const <String>[];
    }
    final fromStdout = parseLddMissingLibs(out.stdout);
    final fromStderr = parseMissingSharedLibsFromStderr(out.stderr);
    if (fromStderr.isEmpty) {
      return fromStdout;
    }
    final merged = <String>[...fromStdout];
    for (final lib in fromStderr) {
      if (!merged.contains(lib)) {
        merged.add(lib);
      }
    }
    return merged;
  }
}

/// Reads up to the first 16 bytes of [path], returning null on any I/O error.
List<int>? defaultReadBinaryHeader(String path) {
  RandomAccessFile? raf;
  try {
    final f = File(path);
    if (!f.existsSync()) {
      return null;
    }
    raf = f.openSync(mode: FileMode.read);
    return raf.readSync(16);
  } on Object {
    return null;
  } finally {
    try {
      raf?.closeSync();
    } on Object {
      // ignore close errors
    }
  }
}

/// Builds an [LddRunner] backed by [startProcess] with `LC_ALL=C` and a bounded timeout
/// so `ldd` never hangs or localizes `"not found"`.
LddRunner lddRunnerFor(LddProcessStarter startProcess) => (
  String binaryPath, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool includeParentEnvironment = true,
  Duration timeout = defaultLddTimeout,
}) async {
  final lddEnv = <String, String>{
    ...?environment,
    'LC_ALL': 'C',
  };
  Process? proc;
  try {
    proc = await startProcess(
      'ldd',
      <String>[binaryPath],
      workingDirectory: workingDirectory,
      environment: lddEnv,
      includeParentEnvironment: includeParentEnvironment,
      runInShell: false,
      mode: ProcessStartMode.normal,
    );
    final stdoutFuture = proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
    final stderrFuture = proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
    final code = await proc.exitCode.timeout(timeout);
    final out = await stdoutFuture.timeout(const Duration(milliseconds: 500), onTimeout: () => '');
    final err = await stderrFuture.timeout(const Duration(milliseconds: 500), onTimeout: () => '');
    return LddOutput(exitCode: code, stdout: out, stderr: err);
  } on TimeoutException {
    proc?.kill(ProcessSignal.sigkill);
    return null;
  } on Object {
    return null;
  }
};
