/// Windows parts of the library through dart:ffi: the registry (read only), Authenticode by WinVerifyTrust, files held without
/// write or delete sharing, installers started through the shell. On other systems the classes answer "not here".
library;

import 'dart:async';
import 'dart:convert' show ascii;
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import '../common/bytes.dart' show hexOf;
import '../common/sha256.dart';
import 'library_download.dart' show DownloadRefused;
import 'library_io.dart' show verifyFileSha256OffThread;
import 'library_redist.dart';
import 'library_steam.dart';

final class _Heap implements Allocator {
  _Heap() {
    final k = DynamicLibrary.open('kernel32.dll');
    _heap = k.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('GetProcessHeap')();
    _alloc = k.lookupFunction<Pointer<Void> Function(Pointer<Void>, Uint32, IntPtr), Pointer<Void> Function(Pointer<Void>, int, int)>('HeapAlloc');
    _free = k.lookupFunction<Int32 Function(Pointer<Void>, Uint32, Pointer<Void>), int Function(Pointer<Void>, int, Pointer<Void>)>('HeapFree');
  }
  late final Pointer<Void> _heap;
  late final Pointer<Void> Function(Pointer<Void>, int, int) _alloc;
  late final int Function(Pointer<Void>, int, Pointer<Void>) _free;

  @override
  Pointer<T> allocate<T extends NativeType>(int byteCount, {int? alignment}) {
    final p = _alloc(_heap, 8, byteCount); // HEAP_ZERO_MEMORY
    if (p.address == 0) throw StateError('out of memory');
    return p.cast<T>();
  }

  @override
  void free(Pointer<NativeType> pointer) => _free(_heap, 0, pointer.cast());
}

_Heap? _heapOnce;
_Heap get _mem => _heapOnce ??= _Heap();

Pointer<Uint16> _wide(String s) {
  final p = _mem<Uint16>(s.length + 1);
  for (var i = 0; i < s.length; i++) {
    p[i] = s.codeUnitAt(i);
  }
  p[s.length] = 0;
  return p;
}

Pointer<Uint8> _ascii(String s) {
  final p = _mem<Uint8>(s.length + 1);
  for (var i = 0; i < s.length; i++) {
    p[i] = s.codeUnitAt(i);
  }
  p[s.length] = 0;
  return p;
}

String _fromWide(Pointer<Uint16> p, int maxUnits) {
  final units = <int>[];
  for (var i = 0; i < maxUnits && p[i] != 0; i++) {
    units.add(p[i]);
  }
  return String.fromCharCodes(units);
}

typedef _RegGetValueC = Int32 Function(IntPtr, Pointer<Uint16>, Pointer<Uint16>, Uint32, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>);
typedef _RegGetValueD = int Function(int, Pointer<Uint16>, Pointer<Uint16>, int, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>);
typedef _RegOpenC = Int32 Function(IntPtr, Pointer<Uint16>, Uint32, Uint32, Pointer<IntPtr>);
typedef _RegOpenD = int Function(int, Pointer<Uint16>, int, int, Pointer<IntPtr>);
typedef _RegEnumC = Int32 Function(IntPtr, Uint32, Pointer<Uint16>, Pointer<Uint32>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _RegEnumD = int Function(int, int, Pointer<Uint16>, Pointer<Uint32>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>);

/// The registry of this Windows, read only. Values up to 32 KB.
class WinRegistry implements RegistryReader {
  WinRegistry() {
    if (!Platform.isWindows) return;
    final a = DynamicLibrary.open('advapi32.dll');
    _get = a.lookupFunction<_RegGetValueC, _RegGetValueD>('RegGetValueW');
    _open = a.lookupFunction<_RegOpenC, _RegOpenD>('RegOpenKeyExW');
    _enum = a.lookupFunction<_RegEnumC, _RegEnumD>('RegEnumKeyExW');
    _close = a.lookupFunction<Int32 Function(IntPtr), int Function(int)>('RegCloseKey');
  }
  _RegGetValueD? _get;
  _RegOpenD? _open;
  _RegEnumD? _enum;
  int Function(int)? _close;

  static (int, String)? _split(String key) {
    final i = key.indexOf(r'\');
    final hive = (i < 0 ? key : key.substring(0, i)).toUpperCase();
    final h = switch (hive) {
      'HKEY_CLASSES_ROOT' || 'HKCR' => 0x80000000,
      'HKEY_CURRENT_USER' || 'HKCU' => 0x80000001,
      'HKEY_LOCAL_MACHINE' || 'HKLM' => 0x80000002,
      _ => null,
    };
    if (h == null) return null;
    return (h.toSigned(32), i < 0 ? '' : key.substring(i + 1));
  }

  @override
  String? value(String key, String name, {bool view64 = true}) {
    final g = _get;
    final k = _split(key);
    if (g == null || k == null || key.length > 1000 || name.length > 300) return null;
    final sub = _wide(k.$2), nm = _wide(name), size = _mem<Uint32>(), type = _mem<Uint32>();
    final flags = 0x2 | (view64 ? 0x10000 : 0x20000);
    try {
      size.value = 0;
      if (g(k.$1, sub, nm, flags, type, nullptr, size) != 0 || size.value == 0 || size.value > 32768) return null;
      final buf = _mem<Uint16>(size.value ~/ 2 + 1);
      try {
        if (g(k.$1, sub, nm, flags, type, buf.cast(), size) != 0) return null;
        return _fromWide(buf, size.value ~/ 2);
      } finally {
        _mem.free(buf);
      }
    } finally {
      for (final p in [sub, nm, size, type]) {
        _mem.free(p);
      }
    }
  }

  @override
  List<String> subKeys(String key, {bool view64 = true, int max = 500}) {
    final o = _open, e = _enum, c = _close;
    final k = _split(key);
    if (o == null || e == null || c == null || k == null) return const [];
    final sub = _wide(k.$2), h = _mem<IntPtr>(), name = _mem<Uint16>(260), len = _mem<Uint32>();
    final out = <String>[];
    var opened = false;
    try {
      if (o(k.$1, sub, 0, 0x20019 | (view64 ? 0x100 : 0x200), h) != 0) return const [];
      opened = true;
      for (var i = 0; i < max; i++) {
        len.value = 256;
        if (e(h.value, i, name, len, nullptr, nullptr, nullptr, nullptr) != 0) break;
        out.add(_fromWide(name, len.value));
      }
      return out;
    } finally {
      if (opened) c(h.value);
      for (final p in [sub, h, name, len]) {
        _mem.free(p);
      }
    }
  }
}

final class _Guid extends Struct {
  @Uint32()
  external int d1;
  @Uint16()
  external int d2;
  @Uint16()
  external int d3;
  @Array(8)
  external Array<Uint8> d4;
}

final class _FileInfo extends Struct {
  @Uint32()
  external int cbStruct;
  external Pointer<Uint16> path;
  external Pointer<Void> hFile;
  external Pointer<_Guid> known;
}

final class _TrustData extends Struct {
  @Uint32()
  external int cbStruct;
  external Pointer<Void> policy;
  external Pointer<Void> sip;
  @Uint32()
  external int uiChoice;
  @Uint32()
  external int revocation;
  @Uint32()
  external int unionChoice;
  external Pointer<_FileInfo> file;
  @Uint32()
  external int stateAction;
  external Pointer<Void> state;
  external Pointer<Uint16> url;
  @Uint32()
  external int provFlags;
  @Uint32()
  external int uiContext;
  external Pointer<Void> sigSettings;
}

typedef _WvtC = Int32 Function(Pointer<Void>, Pointer<_Guid>, Pointer<_TrustData>);
typedef _WvtD = int Function(Pointer<Void>, Pointer<_Guid>, Pointer<_TrustData>);

final class _ByHandleFileInfo extends Struct {
  @Uint32()
  external int fileAttributes;
  @Uint32()
  external int creationTimeLow;
  @Uint32()
  external int creationTimeHigh;
  @Uint32()
  external int lastAccessTimeLow;
  @Uint32()
  external int lastAccessTimeHigh;
  @Uint32()
  external int lastWriteTimeLow;
  @Uint32()
  external int lastWriteTimeHigh;
  @Uint32()
  external int volumeSerialNumber;
  @Uint32()
  external int fileSizeHigh;
  @Uint32()
  external int fileSizeLow;
  @Uint32()
  external int numberOfLinks;
  @Uint32()
  external int fileIndexHigh;
  @Uint32()
  external int fileIndexLow;
}

class _WinHeld implements HeldFile {
  _WinHeld(this._h, this._close, {this.canonicalPath = ''});
  final int _h;
  final int Function(int) _close;
  @override
  final String canonicalPath;
  bool _done = false;
  @override
  void release() {
    if (_done) return;
    _done = true;
    _close(_h);
  }
}

/// WinVerifyTrust (Windows XP and newer) and the signer CN with whole-chain revocation checking.
/// When [allowRevocationOffline] is true (default, for redistributables pinned by SHA-256), falls back
/// to offline chain verification only if neither online nor cached revocation data is available.
/// When [allowRevocationOffline] is false, online or cached revocation verification is strictly required.
class WinInstallerTrust implements AsyncInstallerTrust {
  WinInstallerTrust({this.allowRevocationOffline = true}) {
    if (!Platform.isWindows) return;
    final w = DynamicLibrary.open('wintrust.dll');
    _wvt = w.lookupFunction<_WvtC, _WvtD>('WinVerifyTrust');
    _provData = w.lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('WTHelperProvDataFromStateData');
    _signer = w.lookupFunction<Pointer<Void> Function(Pointer<Void>, Uint32, Int32, Uint32), Pointer<Void> Function(Pointer<Void>, int, int, int)>(
        'WTHelperGetProvSignerFromChain');
    final c = DynamicLibrary.open('crypt32.dll');
    _name = c.lookupFunction<Uint32 Function(Pointer<Void>, Uint32, Uint32, Pointer<Void>, Pointer<Uint16>, Uint32),
        int Function(Pointer<Void>, int, int, Pointer<Void>, Pointer<Uint16>, int)>('CertGetNameStringW');
    final k = DynamicLibrary.open('kernel32.dll');
    _create = k.lookupFunction<IntPtr Function(Pointer<Uint16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, IntPtr),
        int Function(Pointer<Uint16>, int, int, Pointer<Void>, int, int, int)>('CreateFileW');
    _read = k.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>), int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>(
        'ReadFile');
    _fileInfo = k.lookupFunction<Int32 Function(IntPtr, Pointer<_ByHandleFileInfo>), int Function(int, Pointer<_ByHandleFileInfo>)>('GetFileInformationByHandle');
    _finalPath = k.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint16>, Uint32, Uint32), int Function(int, Pointer<Uint16>, int, int)>('GetFinalPathNameByHandleW');
    _closeH = k.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  }
  final bool allowRevocationOffline;
  _WvtD? _wvt;
  late final Pointer<Void> Function(Pointer<Void>) _provData;
  late final Pointer<Void> Function(Pointer<Void>, int, int, int) _signer;
  late final int Function(Pointer<Void>, int, int, Pointer<Void>, Pointer<Uint16>, int) _name;
  late final int Function(Pointer<Uint16>, int, int, Pointer<Void>, int, int, int) _create;
  late final int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>) _read;
  late final int Function(int, Pointer<_ByHandleFileInfo>) _fileInfo;
  late final int Function(int, Pointer<Uint16>, int, int) _finalPath;
  late final int Function(int) _closeH;

  static const int _fileAttrDirectory = 0x10;
  static const int _fileAttrNormal = 0x80;
  static const int _fileAttrReparsePoint = 0x400;
  static const int _fileFlagOpenReparsePoint = 0x00200000;
  static const int _certNameAttrType = 3;
  static const String _oidCommonName = '2.5.4.3';

  String _finalPathOfHandle(int h) {
    const cap = 4096;
    final buf = _mem<Uint16>(cap);
    try {
      final n = _finalPath(h, buf, cap, 0);
      if (n == 0 || n >= cap) return '';
      final raw = _fromWide(buf, n);
      if (raw.startsWith(r'\\?\UNC\')) return r'\\' + raw.substring(8);
      if (raw.startsWith(r'\\?\') && raw.length > 6 && raw[5] == ':') return raw.substring(4);
      return raw;
    } finally {
      _mem.free(buf);
    }
  }

  (bool ok, int size) _inspectHandle(int h) {
    final info = _mem<_ByHandleFileInfo>();
    try {
      if (_fileInfo(h, info) == 0) return (false, 0);
      final attrs = info.ref.fileAttributes;
      if ((attrs & _fileAttrReparsePoint) != 0 || (attrs & _fileAttrDirectory) != 0) {
        return (false, 0);
      }
      final size = (info.ref.fileSizeHigh << 32) | info.ref.fileSizeLow;
      return (true, size);
    } finally {
      _mem.free(info);
    }
  }

  static const int _wtdUiNone = 2;
  static const int _wtdRevokeNone = 0;
  static const int _wtdRevokeWholeChain = 1;
  static const int _wtdChoiceFile = 1;
  static const int _wtdStateVerify = 1;
  static const int _wtdStateClose = 2;
  static const int _wtdRevocationCheckChainExcludeRoot = 0x00000080;
  static const int _wtdCacheOnlyUrlRetrieval = 0x00001000;
  static const int _cryptERevocationOffline = 0x80092013;
  static const int _certERevocationFailure = 0x800B010E;

  (int, String) _verifyOnce(String file, {required int revocation, required int provFlags}) {
    final wvt = _wvt!;
    final g = _mem<_Guid>();
    g.ref
      ..d1 = 0x00AAC56B
      ..d2 = 0xCD44
      ..d3 = 0x11d0;
    const d4 = [0x8C, 0xC2, 0x00, 0xC0, 0x4F, 0xC2, 0x95, 0xEE];
    for (var i = 0; i < 8; i++) {
      g.ref.d4[i] = d4[i];
    }
    final path = _wide(file);
    final fi = _mem<_FileInfo>();
    fi.ref
      ..cbStruct = sizeOf<_FileInfo>()
      ..path = path;
    final td = _mem<_TrustData>();
    td.ref
      ..cbStruct = sizeOf<_TrustData>()
      ..uiChoice = _wtdUiNone
      ..revocation = revocation
      ..unionChoice = _wtdChoiceFile
      ..file = fi
      ..stateAction = _wtdStateVerify
      ..provFlags = provFlags;
    try {
      final r = wvt(nullptr, g, td);
      var cn = '';
      if (r == 0) {
        try {
          final pd = _provData(td.ref.state);
          if (pd.address != 0) {
            final sg = _signer(pd, 0, 0, 0);
            if (sg.address != 0) {
              final chainCount = Pointer<Uint32>.fromAddress(sg.address + 12).value;
              final chain = Pointer<Pointer<Void>>.fromAddress(sg.address + 16).value;
              if (chainCount > 0 && chain.address != 0) {
                final cert = Pointer<Pointer<Void>>.fromAddress(chain.address + sizeOf<IntPtr>()).value;
                if (cert.address != 0) {
                  final oid = _ascii(_oidCommonName);
                  final buf = _mem<Uint16>(260);
                  try {
                    final n = _name(cert, _certNameAttrType, 0, oid.cast(), buf, 260);
                    if (n > 1) cn = _fromWide(buf, n);
                  } finally {
                    _mem.free(oid);
                    _mem.free(buf);
                  }
                }
              }
            }
          }
        } on Object {
          cn = '';
        }
      }
      td.ref.stateAction = _wtdStateClose;
      wvt(nullptr, g, td);
      return (r, cn);
    } finally {
      for (final p in [g, path, fi, td]) {
        _mem.free(p);
      }
    }
  }

  /// (WinVerifyTrust result, signer CN). Only returns a non-empty CN when WinVerifyTrust succeeded (r == 0).
  (int, String) _verify(String file, {bool? allowRevocationOffline}) {
    final allowOffline = allowRevocationOffline ?? this.allowRevocationOffline;
    final first = _verifyOnce(
      file,
      revocation: _wtdRevokeWholeChain,
      provFlags: _wtdRevocationCheckChainExcludeRoot,
    );
    final code = first.$1 & 0xFFFFFFFF;
    if (code != _cryptERevocationOffline && code != _certERevocationFailure) {
      return first;
    }
    // Offline or unreachable CRL/OCSP: try cached revocation data first so known-revoked certs still fail.
    final cached = _verifyOnce(
      file,
      revocation: _wtdRevokeWholeChain,
      provFlags: _wtdRevocationCheckChainExcludeRoot | _wtdCacheOnlyUrlRetrieval,
    );
    final cachedCode = cached.$1 & 0xFFFFFFFF;
    if (cachedCode != _cryptERevocationOffline && cachedCode != _certERevocationFailure) {
      return cached;
    }
    if (!allowOffline) {
      return cached;
    }
    // No network and no cached CRL available: fall back to offline chain verification.
    return _verifyOnce(
      file,
      revocation: _wtdRevokeNone,
      provFlags: _wtdCacheOnlyUrlRetrieval,
    );
  }

  @override
  String? check(String file, String signer, {bool? allowRevocationOffline}) {
    if (_wvt == null) return 'Signature checks need Windows.';
    if (!File(file).existsSync()) return 'File not found.';
    final (r, cn) = _verify(file, allowRevocationOffline: allowRevocationOffline);
    if (r != 0) return 'The signature is not valid (0x${(r & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0')}).';
    return cn == signer ? null : 'Signed by ${cn.isNotEmpty ? cn : 'someone else'}, not by $signer.';
  }

  @override
  String signerName(String file) {
    if (_wvt == null || !File(file).existsSync()) return '';
    final (r, cn) = _verify(file);
    return r == 0 ? cn : '';
  }

  @override
  HeldFile? hold(String file, String? sha256, {int maxBytes = maxRedistBytes}) {
    if (_wvt == null) return null;
    final p = _wide(file);
    // GENERIC_READ, FILE_SHARE_READ, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT
    final h = _create(p, 0x80000000, 1, nullptr, 3, _fileAttrNormal | _fileFlagOpenReparsePoint, 0);
    _mem.free(p);
    if (h == -1 || h == 0) return null;
    final (okHandle, handleSize) = _inspectHandle(h);
    final canon = okHandle ? _finalPathOfHandle(h) : '';
    final held = _WinHeld(h, _closeH, canonicalPath: canon);
    if (!okHandle || canon.isEmpty || handleSize < 0 || handleSize > maxBytes) {
      held.release();
      return null;
    }
    if (sha256 == null) return held;
    final buf = _mem<Uint8>(1 << 20), got = _mem<Uint32>();
    try {
      final s = Sha256Hasher();
      var total = 0;
      while (true) {
        if (_read(h, buf, 1 << 20, got, nullptr) == 0) {
          held.release();
          return null;
        }
        final n = got.value;
        if (n == 0) break;
        total += n;
        if (total > maxBytes) {
          held.release();
          return null;
        }
        s.add(buf.asTypedList(n));
      }
      if (hexOf(s.close()) != sha256.toLowerCase()) {
        held.release();
        return null;
      }
      return held;
    } finally {
      _mem.free(buf);
      _mem.free(got);
    }
  }

  @override
  Future<HeldFile?> holdAsync(String file, String? sha256, {int maxBytes = maxRedistBytes, Future<void>? cancel}) async {
    if (_wvt == null) return null;
    if (FileSystemEntity.typeSync(file, followLinks: false) != FileSystemEntityType.file) return null;
    final p = _wide(file);
    // GENERIC_READ, FILE_SHARE_READ, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT
    final h = _create(p, 0x80000000, 1, nullptr, 3, _fileAttrNormal | _fileFlagOpenReparsePoint, 0);
    _mem.free(p);
    if (h == -1 || h == 0) return null;
    final (okHandle, len) = _inspectHandle(h);
    final canon = okHandle ? _finalPathOfHandle(h) : '';
    final held = _WinHeld(h, _closeH, canonicalPath: canon);
    try {
      if (!okHandle || canon.isEmpty || len < 0 || len > maxBytes) {
        held.release();
        return null;
      }
      final want = (sha256 ?? '').trim().toLowerCase();
      if (want.isEmpty) return held;
      final ok = await verifyFileSha256OffThread(canon, want, expectedSize: len, cancel: cancel);
      if (!ok) {
        held.release();
        return null;
      }
      return held;
    } on DownloadRefused {
      held.release();
      rethrow;
    } on Object {
      held.release();
      return null;
    }
  }
}

final class _ShellInfo extends Struct {
  @Uint32()
  external int cbSize;
  @Uint32()
  external int fMask;
  external Pointer<Void> hwnd;
  external Pointer<Uint16> verb;
  external Pointer<Uint16> file;
  external Pointer<Uint16> parameters;
  external Pointer<Uint16> directory;
  @Int32()
  external int nShow;
  external Pointer<Void> hInstApp;
  external Pointer<Void> idList;
  external Pointer<Uint16> cls;
  external Pointer<Void> hkeyClass;
  @Uint32()
  external int hotKey;
  external Pointer<Void> icon;
  external Pointer<Void> process;
}

/// Exit codes of a setup program that count as done: 0, the restart requests 3010 and 1641, and 1638 (the runtime setups
/// report "another version is already installed" so).
const Set<int> shellOkExitCodes = <int>{0, 3010, 1641, 1638};

/// What GetExitCodeProcess answers for a process that still runs.
const int _stillActive = 259;

/// The reason for the exit [code] of a setup program as one sentence; null = it is done. A process that still runs
/// (STILL_ACTIVE) is no verdict.
String? shellExitProblem(int code, {Set<int> ok = shellOkExitCodes}) {
  if (code == _stillActive || ok.contains(code)) {
    return null;
  }
  return 'The installer ended with code $code. It was cancelled or failed. Start the install again.';
}

String? _shellRun((String, String, int, List<int>) a) {
  final (exe, args, ms, okCodes) = a;
  final s = DynamicLibrary.open('shell32.dll');
  final run = s.lookupFunction<Int32 Function(Pointer<_ShellInfo>), int Function(Pointer<_ShellInfo>)>('ShellExecuteExW');
  final k = DynamicLibrary.open('kernel32.dll');
  final wait = k.lookupFunction<Uint32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('WaitForSingleObject');
  final close = k.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('CloseHandle');
  final err = k.lookupFunction<Uint32 Function(), int Function()>('GetLastError');
  final exitOf = k.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Uint32>), int Function(Pointer<Void>, Pointer<Uint32>)>('GetExitCodeProcess');
  final heap = _Heap();
  final info = heap<_ShellInfo>();
  final code = heap<Uint32>();
  final f = _wide(exe), p = _wide(args), d = _wide(File(exe).parent.path);
  info.ref
    ..cbSize = sizeOf<_ShellInfo>()
    ..fMask = 0x40
    ..file = f
    ..parameters = p
    ..directory = d
    ..nShow = 1;
  try {
    if (run(info) == 0) return err() == 1223 ? 'Cancelled.' : 'The installer could not be started.';
    final h = info.ref.process;
    // no handle: the shell handed the start to a program that already runs, nothing to wait for
    if (h.address == 0) return null;
    try {
      final r = wait(h, ms);
      if (r == 0x102) return 'The installer still runs.';
      return r == 0 && exitOf(h, code) != 0 ? shellExitProblem(code.value, ok: okCodes.toSet()) : null;
    } finally {
      close(h);
    }
  } finally {
    for (final x in [info, code, f, p, d]) {
      heap.free(x);
    }
  }
}

Future<void> _shellRunCancelable((String, String, int, List<int>, SendPort) a) async {
  final (exe, args, ms, okCodes, reply) = a;
  final cancelPort = ReceivePort();
  var cancelled = false;
  cancelPort.listen((_) => cancelled = true);
  reply.send(cancelPort.sendPort);

  final s = DynamicLibrary.open('shell32.dll');
  final run = s.lookupFunction<Int32 Function(Pointer<_ShellInfo>), int Function(Pointer<_ShellInfo>)>('ShellExecuteExW');
  final k = DynamicLibrary.open('kernel32.dll');
  final wait = k.lookupFunction<Uint32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('WaitForSingleObject');
  final terminate = k.lookupFunction<Int32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('TerminateProcess');
  final close = k.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('CloseHandle');
  final err = k.lookupFunction<Uint32 Function(), int Function()>('GetLastError');
  final exitOf = k.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Uint32>), int Function(Pointer<Void>, Pointer<Uint32>)>('GetExitCodeProcess');
  final heap = _Heap();
  final info = heap<_ShellInfo>();
  final code = heap<Uint32>();
  final f = _wide(exe), p = _wide(args), d = _wide(File(exe).parent.path);
  info.ref
    ..cbSize = sizeOf<_ShellInfo>()
    ..fMask = 0x40
    ..file = f
    ..parameters = p
    ..directory = d
    ..nShow = 1;
  Pointer<Void> h = nullptr;
  String? result;
  try {
    if (run(info) == 0) {
      result = err() == 1223 ? 'Cancelled.' : 'The installer could not be started.';
    } else {
      h = info.ref.process;
      if (h.address != 0) {
        final sw = Stopwatch()..start();
        while (true) {
          final r = wait(h, 0);
          if (r == 0) {
            result = exitOf(h, code) != 0 ? shellExitProblem(code.value, ok: okCodes.toSet()) : null;
            break;
          }
          if (cancelled) {
            // Only the exact process handle started above; ignored if elevated.
            terminate(h, 1);
            result = 'Cancelled.';
            break;
          }
          if (ms != 0xFFFFFFFF && sw.elapsedMilliseconds >= ms) {
            result = 'The installer still runs.';
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    }
  } finally {
    if (h.address != 0) close(h);
    for (final x in [info, code, f, p, d]) {
      heap.free(x);
    }
    cancelPort.close();
  }
  reply.send(result);
}

/// Starts an installer through the shell (ShellExecuteEx, it asks for administrator rights itself) and waits off the main isolate.
/// When [cancel] completes while the process is running, stops waiting and terminates that handle when permitted.
/// An exit code outside [okCodes] ends as its reason ([shellExitProblem]), so an installer the user aborted is not "done".
Future<String?> winShellStart(String exe, String args, int waitMs, {Future<void>? cancel, Set<int> okCodes = shellOkExitCodes}) async {
  if (!Platform.isWindows) return 'Only on Windows.';
  final ok = okCodes.toList(growable: false);
  if (cancel == null) return Isolate.run(() => _shellRun((exe, args, waitMs, ok)));
  final rp = ReceivePort();
  try {
    final done = Completer<String?>();
    SendPort? cancelSend;
    var cancelWanted = false;
    unawaited(
      cancel.then((_) {
        cancelWanted = true;
        cancelSend?.send(null);
      }),
    );
    rp.listen((msg) {
      if (msg is SendPort) {
        cancelSend = msg;
        if (cancelWanted) msg.send(null);
      } else if (!done.isCompleted) {
        if (msg == null || msg is String) {
          done.complete(msg as String?);
        } else if (msg is List && msg.isNotEmpty) {
          done.complete('${msg.first}');
        } else {
          done.complete('The installer could not be started.');
        }
      }
    });
    await Isolate.spawn(_shellRunCancelable, (exe, args, waitMs, ok, rp.sendPort), onError: rp.sendPort);
    return await done.future;
  } finally {
    rp.close();
  }
}

final class _MotwKernel {
  _MotwKernel() {
    final k = DynamicLibrary.open('kernel32.dll');
    createFile = k.lookupFunction<
        IntPtr Function(Pointer<Uint16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, IntPtr),
        int Function(Pointer<Uint16>, int, int, Pointer<Void>, int, int, int)>('CreateFileW');
    writeFile = k.lookupFunction<
        Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>),
        int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>('WriteFile');
    closeHandle = k.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  }
  late final int Function(Pointer<Uint16>, int, int, Pointer<Void>, int, int, int) createFile;
  late final int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>) writeFile;
  late final int Function(int) closeHandle;
}

_MotwKernel? _motwKernel;

/// Formats plain ANSI CRLF Zone.Identifier content (no BOM).
/// Omits HostUrl when [hostUrl] is null, empty, not https://, or contains control/non-ASCII characters.
String formatZoneIdentifier(String? hostUrl) {
  final u = hostUrl?.trim() ?? '';
  final safeUrl = u.startsWith('https://') && u.length <= 2048 && !u.codeUnits.any((c) => c < 0x20 || c > 0x7E) ? u : '';
  return safeUrl.isNotEmpty ? '[ZoneTransfer]\r\nZoneId=3\r\nHostUrl=$safeUrl\r\n' : '[ZoneTransfer]\r\nZoneId=3\r\n';
}

/// Writes Windows Mark-of-the-Web (`$path:Zone.Identifier` ADS) using CreateFileW.
/// Best-effort: silently ignores errors on FAT/exFAT/network shares and is a no-op outside Windows.
void winMarkDownloaded(String path, {String? hostUrl}) {
  if (!Platform.isWindows || path.isEmpty) return;
  try {
    if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) return;
    final winPath = path.replaceAll('/', r'\');
    final colonAfterDrive = winPath.length > 2 ? winPath.indexOf(':', 2) : -1;
    if (colonAfterDrive >= 0) return;
    final adsPath = '$winPath:Zone.Identifier';
    final k = _motwKernel ??= _MotwKernel();
    final bytes = ascii.encode(formatZoneIdentifier(hostUrl));
    final wide = _wide(adsPath);
    final buf = _mem<Uint8>(bytes.length);
    final written = _mem<Uint32>();
    var h = -1;
    try {
      buf.asTypedList(bytes.length).setAll(0, bytes);
      // GENERIC_WRITE (0x40000000), FILE_SHARE_READ | FILE_SHARE_WRITE (3), CREATE_ALWAYS (2),
      // FILE_ATTRIBUTE_NORMAL (0x80) | FILE_FLAG_OPEN_REPARSE_POINT (0x00200000)
      h = k.createFile(wide, 0x40000000, 3, nullptr, 2, 0x80 | 0x00200000, 0);
      if (h == -1 || h == 0) return;
      k.writeFile(h, buf, bytes.length, written, nullptr);
    } finally {
      if (h != -1 && h != 0) k.closeHandle(h);
      _mem.free(wide);
      _mem.free(buf);
      _mem.free(written);
    }
  } on Object {
    // Best-effort: FAT, exFAT, and some network shares do not support NTFS alternate data streams.
  }
}
