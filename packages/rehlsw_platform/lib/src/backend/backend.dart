import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// The system as the User-Agent names it.
class SystemInfo {
  const SystemInfo(this.os, this.osVersion, this.arch);
  final String os, osVersion, arch;

  static SystemInfo? _current;
  static SystemInfo get current => _current ??= detect();

  static SystemInfo detect() {
    final os = Platform.isWindows ? 'windows' : Platform.isMacOS ? 'macos' : 'linux';
    final arch = switch (Abi.current()) {
      Abi.windowsX64 || Abi.linuxX64 || Abi.macosX64 => 'x64',
      Abi.windowsIA32 || Abi.linuxIA32 => 'x86',
      Abi.windowsArm64 || Abi.linuxArm64 || Abi.macosArm64 => 'arm64',
      Abi.linuxArm => 'arm',
      _ => 'other',
    };
    String ver;
    try {
      ver = Platform.isWindows ? _windowsVersion() : Platform.isLinux ? linuxVersion(File('/etc/os-release').readAsLinesSync().take(100)) : 'unknown';
    } on Object {
      ver = 'unknown';
    }
    return SystemInfo(os, ver, arch);
  }

  /// Linux: `ID VERSION_ID` of /etc/os-release (id a-z0-9-_. up to 24, version digits and dots up to 12, no id = unknown).
  static String linuxVersion(Iterable<String> lines) {
    var id = '', v = '';
    for (final l in lines) {
      if (l.startsWith('ID=')) id = l.substring(3);
      if (l.startsWith('VERSION_ID=')) v = l.substring(11);
    }
    String keep(String s, RegExp ok, int max) {
      final t = s.replaceAll('"', '').toLowerCase();
      final b = StringBuffer();
      for (final ch in t.split('')) {
        if (b.length >= max) break;
        if (ok.hasMatch(ch)) b.write(ch);
      }
      return b.toString();
    }

    id = keep(id, RegExp(r'[a-z0-9._-]'), 24);
    v = keep(v, RegExp(r'[0-9.]'), 12);
    return id.isEmpty ? 'unknown' : v.isNotEmpty ? '$id $v' : id;
  }

  /// Windows: MAJOR.MINOR.BUILD.UBR (RtlGetVersion and the UBR registry value).
  static String _windowsVersion() {
    final ntdll = DynamicLibrary.open('ntdll.dll');
    final rtl = ntdll.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('RtlGetVersion');
    final info = calloc<Uint8>(284);
    int major, minor, build;
    try {
      info.cast<Uint32>().value = 284;
      if (rtl(info) != 0) return 'unknown';
      final v = info.cast<Uint32>().asTypedList(5);
      major = v[1];
      minor = v[2];
      build = v[3];
    } finally {
      calloc.free(info);
    }
    var ubr = 0;
    final adv = DynamicLibrary.open('advapi32.dll');
    final get = adv.lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>),
        int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>)>('RegGetValueW');
    final key = r'SOFTWARE\Microsoft\Windows NT\CurrentVersion'.toNativeUtf16(), name = 'UBR'.toNativeUtf16();
    final data = calloc<Uint32>(), size = calloc<Uint32>()..value = 4;
    try {
      final hklm = 0x80000002.toSigned(32);
      const dword = 0x10;
      if (get(hklm, key, name, dword, nullptr, data, size) == 0) ubr = data.value;
    } finally {
      calloc.free(key);
      calloc.free(name);
      calloc.free(data);
      calloc.free(size);
    }
    return '$major.$minor.$build.$ubr';
  }
}

/// Formats `reHLSW/VERSION (OS; OSVERSION; ARCH)`.
String userAgentOf(String version, SystemInfo s) => 'reHLSW/$version (${s.os}; ${s.osVersion}; ${s.arch})';

/// Local crash report scrubbing and signature helpers (used for local logs; no network uploads).
abstract final class CrashUpload {
  static const int maxFile = 2000000, maxChars = 60000, maxSignature = 300;
  static const String cutNote = '\n... (cut)';
  static final RegExp _ip4 = RegExp(r'\b\d{1,3}(?:\.\d{1,3}){3}(?::\d{1,5})?\b');
  static final RegExp _ip6 = RegExp(r'\[?(?:[0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{0,4}\]?(?::\d{1,5})?');
  static final RegExp _frame = RegExp(r'^\s*at ([A-Za-z0-9_.`<>+\[\]]+)\(', multiLine: true);
  static final RegExp _dartFrame = RegExp(r'^#\d{1,4}\s+([A-Za-z0-9_.$<> ]{1,200}?) \(', multiLine: true);
  static final RegExp _splitFrame = RegExp(
    r'^\s*#\d{1,4}\s+abs\s+[0-9a-fA-F]+(?:\s+virt\s+[0-9a-fA-F]+)?\s+([A-Za-z0-9_.$]+\+0x[0-9a-fA-F]+)',
    multiLine: true,
  );
  static final RegExp _splitVirtFrame = RegExp(
    r'^\s*#\d{1,4}\s+abs\s+[0-9a-fA-F]+\s+virt\s+([0-9a-fA-F]+)',
    multiLine: true,
  );

  /// Addresses to `[address]`, own names (3 or more characters, any case) to `[user]`, cut at [max] characters with a note (B81).
  static String scrub(String text, {List<String> ownNames = const [], int max = maxChars}) {
    var t = text.replaceAll(_ip4, '[address]');
    t = t.replaceAllMapped(_ip6, (m) {
      final v = m[0]!;
      final colons = ':'.allMatches(v).length;
      return (colons >= 3 || v.contains('::')) && RegExp(r'[0-9]').hasMatch(v) ? '[address]' : v;
    });
    final seen = <String>{};
    for (final n in ownNames) {
      if (n.length < 3 || !seen.add(n.toLowerCase())) continue;
      t = t.replaceAll(RegExp(RegExp.escape(n), caseSensitive: false), '[user]');
    }
    if (t.length > max) t = '${_cut(t, max - 40)}$cutNote';
    return t;
  }

  static String _cut(String t, int n) {
    var k = n;
    if (k > 0 && k < t.length && t.codeUnitAt(k - 1) >= 0xD800 && t.codeUnitAt(k - 1) <= 0xDBFF) k--;
    return t.substring(0, k);
  }

  /// The exception type (two lines below a line `Exception`, up to `:`) and the first three frames, joined by ` | ` (B82).
  static String signature(String report) {
    final lines = report.split('\n');
    final i = lines.indexWhere((l) => l.trimRight() == 'Exception');
    var type = i >= 0 && i + 2 < lines.length ? lines[i + 2].trim() : '';
    final colon = type.indexOf(':');
    if (colon > 0) type = type.substring(0, colon);
    var frames = _frame.allMatches(report).take(3).map((m) => m[1]!);
    if (frames.isEmpty) frames = _dartFrame.allMatches(report).take(3).map((m) => m[1]!);
    if (frames.isEmpty) frames = _splitFrame.allMatches(report).take(3).map((m) => m[1]!);
    if (frames.isEmpty) frames = _splitVirtFrame.allMatches(report).take(3).map((m) => 'virt:${m[1]!}');
    var sig = [type, ...frames].where((x) => x.isNotEmpty).join(' | ');
    sig = String.fromCharCodes(sig.codeUnits.where((c) => !(c < 0x20 || (c >= 0x7F && c <= 0x9F))));
    return sig.isEmpty ? 'unknown' : sig.length > maxSignature ? sig.substring(0, maxSignature) : sig;
  }
}
