import 'dart:async';

import 'package:rehlsw_core/rehlsw_core.dart' show JobObject;

import 'desktop_io.dart' if (dart.library.js_interop) 'desktop_web.dart' as host;

final RegExp _unsafeUrlChar = RegExp(r'''[\x00-\x20\x7F"'<>`\\|^\{\};!,()]''');
final RegExp _badPercentRx = RegExp(r'%(?![0-9A-Fa-f]{2})');

/// True when [url] is a well-formed https URL with a host, no user info, and no control or shell-breaking characters.
bool isSafeHttpsUrl(String url) {
  if (url.length <= 8 || url.length > 2048 || !url.startsWith('https://') || _unsafeUrlChar.hasMatch(url) || _badPercentRx.hasMatch(url)) {
    return false;
  }
  final u = Uri.tryParse(url);
  return u != null && u.scheme == 'https' && u.hasAuthority && u.host.isNotEmpty && u.userInfo.isEmpty;
}

/// Why a chosen file is not taken; [message] is shown to the user.
class PickRefused implements Exception {
  const PickRefused(this.message);
  final String message;
}

/// Thrown when the native runner does not support `"fileDialog"` or the channel is unavailable,
/// signaling the caller to fall back to external tools.
class NativeFileDialogUnsupported implements Exception {
  const NativeFileDialogUnsupported([this.reason = '']);
  final String reason;
}

/// Native file/folder dialog callback supplied by the UI window runner layer.
typedef NativeFileDialogFn = Future<String?> Function({
  required String mode,
  required String title,
  String? initialDir,
  String? defaultName,
  List<String> extensions,
});

const Symbol _pickOwnerKey = #rehlswPickOwner;
const Symbol _explicitDeepLinkKey = #rehlswExplicitDeepLink;

/// Runs [pick] with file dialogs owned by the window [owner] (a system handle; 0: none), 13 S52i: Windows keeps that
/// window from input until the dialog closes, every other window of the program takes input meanwhile.
Future<T> withPickOwner<T>(int owner, Future<T> Function() pick) =>
    owner == 0 ? pick() : runZoned(pick, zoneValues: <Object?, Object?>{_pickOwnerKey: owner});

/// The owner of a file dialog asked for now ([withPickOwner]); 0: none.
int get pickOwner {
  final o = Zone.current[_pickOwnerKey];
  return o is int ? o : 0;
}

/// Runs [fn] marking URI scheme registration/unregistration as an explicit user opt-in action.
T withExplicitDeepLink<T>(T Function() fn) =>
    runZoned(fn, zoneValues: <Object?, Object?>{_explicitDeepLinkKey: true});

/// True inside [withExplicitDeepLink], distinguishing explicit Settings toggles from silent startup calls.
bool get isExplicitDeepLink => Zone.current[_explicitDeepLinkKey] == true;

/// Platform seam for OS-specific desktop actions (Windows Win32 vs Linux xdg/proc).
/// Keeps Win32 FFI confined to [WinDesktopPlatform] so Linux builds never load Windows DLLs.
abstract class DesktopPlatform {
  const DesktopPlatform();

  static DesktopPlatform current = host.hostDesktop();

  /// Native file/folder dialog hook supplied by the UI layer (for example `NativeWindow.instance.fileDialog`).
  static NativeFileDialogFn? nativeFileDialog;

  bool get isWindows;
  bool get isLinux;

  /// The system asks for fewer animations (13 S56b); read once at start.
  bool reduceMotion() => false;

  /// Program used to open a folder (`explorer.exe` on Windows, `xdg-open` on Linux).
  String get folderOpener;

  /// Read-only check: true when `rehlsw://` is currently registered to open [exePath] (or managed by the OS package).
  bool isDeepLinkRegistered(String exePath) => false;

  Future<bool> registerDeepLink(String exePath);

  /// `links.register` = 0 (16 X71a): the scheme goes when it opens this program; another program's stays.
  Future<bool> unregisterDeepLink(String exePath) async => false;
  Future<String?> pickExe(String title);

  /// 08 G51: a program or a game file (`.rehlsw-game.yml`).
  Future<String?> pickGameFile(String title) => pickExe(title);

  /// Throws [PickRefused] when the chosen file cannot be taken (a browser only).
  Future<String?> pickOpenFile(String title, {String folder = '', String? filter}) => pickExe(title);

  /// The file [path] of [pickOpenFile] was read and is not needed any more; a browser gives its memory back.
  void forgetPicked(String path) {}
  Future<String?> pickSaveFile(String title, {String folder = '', String defaultName = ''}) async => null;
  Future<String?> pickImage(String title);
  Future<String?> pickFolder(String title);
  int? freeBytes(String path);
  String? desktopDir();
  List<int>? itemIdList(String path);
  void openFolder(String path);
  void revealFile(String filePath);
  void openHttpsUrl(String url);
  JobObject? jobFor(int pid);
  Set<String> runningNames();

  /// Exact per-AppID running check for Steam games when supported by the OS; null when unavailable.
  bool? isSteamAppRunning(int appId, {String exePath = '', String modFolder = ''}) => null;

  /// Raw font family names of the system (unsorted, may repeat); cleaned by [systemFonts].
  Future<List<String>> fontFamilies();

  static List<String>? _fonts;

  /// Installed font families, read once: sorted, without duplicates, vertical (@) or odd names, at most 2000.
  static Future<List<String>> systemFonts() async => _fonts ??= cleanFontNames(await current.fontFamilies());

  static List<String> cleanFontNames(Iterable<String> raw) {
    final seen = <String>{};
    final out = <String>[];
    for (final r in raw) {
      final n = r.trim();
      if (n.isEmpty || n.length > 64 || n.startsWith('@') || n.codeUnits.any((u) => u < 0x20 || u == 0x7F)) {
        continue;
      }
      if (seen.add(n.toLowerCase())) {
        out.add(n);
      }
      if (out.length >= 2000) {
        break;
      }
    }
    return out..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  static final RegExp _fontStyleSuffix = RegExp(
    r'[\s-]+(?:'
    r'Extra\s+Light|Ultra\s+Light|Semi\s+Light|Demi\s+Light|'
    r'Semi\s+Bold|Demi\s+Bold|Extra\s+Bold|Ultra\s+Bold|'
    r'Semi\s+Condensed|Extra\s+Condensed|Ultra\s+Condensed|'
    r'ExtraLight|UltraLight|SemiLight|DemiLight|'
    r'SemiBold|DemiBold|ExtraBold|UltraBold|'
    r'SemiCondensed|ExtraCondensed|UltraCondensed|'
    r'Regular|Bold|Italic|Oblique|Condensed|Light|Medium|Black|Thin|Narrow|Heavy'
    r')$',
    caseSensitive: false,
  );

  /// Strips trailing weight, style, and width suffixes to get the base font family name.
  static String baseFontFamily(String name) {
    var s = name.trim();
    while (true) {
      final next = s.replaceFirst(_fontStyleSuffix, '').trim();
      if (next.isEmpty || next == s) {
        return s;
      }
      s = next;
    }
  }

  /// True for internal, icon, symbol, or emoji faces that do not belong in the UI font picker.
  static bool isExcludedUiFont(String name) {
    final l = name.trim().toLowerCase();
    return l.startsWith('admui') ||
        l.startsWith('wingdings') ||
        l == 'webdings' ||
        l.startsWith('webdings ') ||
        l == 'marlett' ||
        l == 'symbol' ||
        l.startsWith('hololens') ||
        l.startsWith('segoe mdl2') ||
        l == 'segoe fluent icons' ||
        l == 'mt extra' ||
        l.startsWith('bookshelf symbol') ||
        l == 'ms reference specialty' ||
        l.contains('emoji');
  }

  /// Extracts unique, alphabetically sorted base UI font families from raw OS font names.
  static List<String> cleanUiFontFamilies(Iterable<String> raw) {
    final valid = cleanFontNames(raw);
    final exactByLower = <String, String>{};
    for (final n in valid) {
      if (!isExcludedUiFont(n)) {
        exactByLower.putIfAbsent(n.toLowerCase(), () => n);
      }
    }
    final byLower = <String, String>{};
    for (final n in valid) {
      if (isExcludedUiFont(n)) {
        continue;
      }
      final base = baseFontFamily(n);
      if (base.isEmpty || isExcludedUiFont(base)) {
        continue;
      }
      final key = base.toLowerCase();
      byLower.putIfAbsent(key, () => exactByLower[key] ?? base);
    }
    return byLower.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }
}

class StubDesktopPlatform extends DesktopPlatform {
  const StubDesktopPlatform();

  @override
  bool get isWindows => false;

  @override
  bool get isLinux => false;

  @override
  String get folderOpener => '/usr/bin/xdg-open';

  @override
  Future<bool> registerDeepLink(String exePath) async => false;

  @override
  Future<String?> pickExe(String title) async => null;

  @override
  Future<String?> pickImage(String title) async => null;

  @override
  Future<String?> pickFolder(String title) async => null;

  @override
  int? freeBytes(String path) => null;

  @override
  String? desktopDir() => null;

  @override
  List<int>? itemIdList(String path) => null;

  @override
  void openFolder(String path) {}

  @override
  void revealFile(String filePath) {}

  @override
  void openHttpsUrl(String url) {}

  @override
  JobObject? jobFor(int pid) => null;

  @override
  Set<String> runningNames() => const <String>{};

  @override
  Future<List<String>> fontFamilies() async => const <String>[];
}
