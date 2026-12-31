import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../common/crypto.dart';
import '../common/fs.dart';
import '../common/fs_io.dart';
import '../common/log.dart';

/// Names of the secrets (16 X30).
abstract final class SecretNames {
  static const String steamKey = 'steam.key';

  static String rcon(String host, int port) => 'rcon.$host:$port';

  /// Where a secret never goes (X30, X42).
  static const List<String> neverIn = ['client.json in plain text', 'log lines', 'crash reports', 'the program folder', 'git'];
}

/// Remembered secrets, never plain text in the settings (16 X30 to X36).
abstract class SecretStore {
  String get(String name);

  /// An empty value forgets the secret.
  void set(String name, String value);

  /// Where the secrets of this system live. On Linux, [baseDir] overrides the XDG/home secrets folder (e.g. portable data dir).
  static SecretStore forSystem({
    required Map<String, String> ini,
    required void Function() saveNow,
    String? baseDir,
    Log? log,
  }) =>
      Platform.isWindows ? DpapiSecretStore(ini, saveNow, log: log) : FileSecretStore.linux(baseDir: baseDir, log: log);
}

/// Windows: DPAPI of the current user, base64 in `Ini` `secret.NAME`, written at once.
class DpapiSecretStore implements SecretStore {
  DpapiSecretStore(this.ini, this.saveNow, {this.log});
  final Map<String, String> ini;
  final void Function() saveNow;
  final Log? log;

  @override
  String get(String name) {
    final b = ini['secret.$name'] ?? '';
    if (b.isEmpty) return '';
    try {
      final decoded = base64.decode(b);
      final raw = Dpapi.unprotect(decoded) ?? Dpapi.unprotect(decoded, entropy: const <int>[]);
      if (raw == null) return '';
      try {
        return utf8.decode(raw, allowMalformed: true);
      } finally {
        raw.fillRange(0, raw.length, 0);
      }
    } on FormatException {
      return '';
    }
  }

  @override
  void set(String name, String value) {
    if (value.isEmpty) {
      ini['secret.$name'] = '';
    } else {
      final p = Dpapi.protect(utf8.encode(value));
      if (p == null) {
        log?.line('Secret: DPAPI refused, not remembered');
        return;
      }
      ini['secret.$name'] = base64.encode(p);
    }
    saveNow();
  }
}

final class _Blob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _ProtectC = Int32 Function(Pointer<_Blob>, Pointer<Utf16>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _ProtectD = int Function(Pointer<_Blob>, Pointer<Utf16>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);
typedef _UnprotectC = Int32 Function(
    Pointer<_Blob>, Pointer<Pointer<Utf16>>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _UnprotectD = int Function(Pointer<_Blob>, Pointer<Pointer<Utf16>>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);
typedef _LocalFreeC = Pointer<Void> Function(Pointer<Void>);

/// CryptProtectData / CryptUnprotectData of crypt32.dll, current user, no UI.
abstract final class Dpapi {
  static const int _uiForbidden = 1;

  /// App-specific DPAPI optional entropy so generic blob scanners cannot blindly unprotect reHLSW entries.
  static final List<int> defaultEntropy = ascii.encode('reHLSW.dpapi.v1');

  /// Protects [data] with [entropy] (defaults to [defaultEntropy]; pass an empty list for legacy no-entropy blobs).
  static Uint8List? protect(List<int> data, {List<int>? entropy}) =>
      _run(data, true, entropy: entropy ?? defaultEntropy);

  /// Unprotects [data] with [entropy] (defaults to [defaultEntropy]; pass an empty list for legacy no-entropy blobs).
  static Uint8List? unprotect(List<int> data, {List<int>? entropy}) =>
      _run(data, false, entropy: entropy ?? defaultEntropy);

  static Uint8List? _run(List<int> data, bool protect, {List<int>? entropy}) {
    if (!Platform.isWindows) return null;
    final crypt = DynamicLibrary.open('crypt32.dll');
    final kernel = DynamicLibrary.open('kernel32.dll');
    final localFree = kernel.lookupFunction<_LocalFreeC, _LocalFreeC>('LocalFree');
    final inB = calloc<_Blob>(), outB = calloc<_Blob>();
    final buf = calloc<Uint8>(data.isEmpty ? 1 : data.length);
    final desc = 'reHLSW'.toNativeUtf16();
    Pointer<_Blob> entB = nullptr;
    Pointer<Uint8> entBuf = nullptr;
    final entLen = entropy?.length ?? 0;
    try {
      buf.asTypedList(data.isEmpty ? 1 : data.length).setRange(0, data.length, data);
      inB.ref
        ..cbData = data.length
        ..pbData = buf;
      if (entLen > 0) {
        entB = calloc<_Blob>();
        entBuf = calloc<Uint8>(entLen);
        entBuf.asTypedList(entLen).setRange(0, entLen, entropy!);
        entB.ref
          ..cbData = entLen
          ..pbData = entBuf;
      }
      final int ok;
      if (protect) {
        final f = crypt.lookupFunction<_ProtectC, _ProtectD>('CryptProtectData');
        ok = f(inB, desc, entB, nullptr, nullptr, _uiForbidden, outB);
      } else {
        final f = crypt.lookupFunction<_UnprotectC, _UnprotectD>('CryptUnprotectData');
        ok = f(inB, nullptr, entB, nullptr, nullptr, _uiForbidden, outB);
      }
      if (ok == 0) return null;
      final outView = outB.ref.pbData.asTypedList(outB.ref.cbData);
      final out = Uint8List.fromList(outView);
      outView.fillRange(0, outView.length, 0);
      localFree(outB.ref.pbData.cast());
      return out;
    } finally {
      buf.asTypedList(data.isEmpty ? 1 : data.length).fillRange(0, data.length, 0);
      calloc.free(buf);
      if (entBuf != nullptr) {
        entBuf.asTypedList(entLen).fillRange(0, entLen, 0);
        calloc.free(entBuf);
      }
      if (entB != nullptr) {
        calloc.free(entB);
      }
      calloc.free(inB);
      calloc.free(outB);
      calloc.free(desc);
    }
  }
}

/// Linux (and systems without DPAPI): one file per secret in `secrets/`, mode 0600 before data is written,
/// protected by owner-only file permissions plus local obfuscation (AES-256-GCM envelope `LBS1` + salt + nonce + tag +
/// ciphertext keyed via HKDF-SHA256 from `MACHINEID|USER`). This is NOT OS keyring encryption: any local process running
/// as the same user with access to `/etc/machine-id` can unwrap it. Without a machine id nothing is remembered.
class FileSecretStore implements SecretStore {
  FileSecretStore({required this.fs, required this.dir, required this.machineKey, this.log});

  /// Resolves the Linux secrets directory: `<baseDir>/secrets` when [baseDir] is set (for portable or REHLSW_DATA installs),
  /// else `$XDG_CONFIG_HOME/rehlsw/secrets` when XDG_CONFIG_HOME is set and absolute, else `$HOME/.config/rehlsw/secrets`.
  static String linuxDir({String? baseDir, Map<String, String>? environment}) {
    if (baseDir != null && baseDir.isNotEmpty) return joinPath(baseDir, 'secrets');
    final env = environment ?? Platform.environment;
    final xdg = (env['XDG_CONFIG_HOME'] ?? '').trim();
    if (xdg.isNotEmpty && xdg.startsWith('/')) {
      return joinPath(joinPath(xdg, 'rehlsw'), 'secrets');
    }
    final home = (env['HOME'] ?? '').trim();
    return home.isEmpty ? '' : '$home/.config/rehlsw/secrets';
  }

  /// Linux file-based secret store respecting [baseDir], `XDG_CONFIG_HOME`, or `$HOME/.config/rehlsw/secrets`.
  factory FileSecretStore.linux({String? baseDir, Map<String, String>? environment, Log? log}) =>
      FileSecretStore(
        fs: const IoFs(),
        dir: linuxDir(baseDir: baseDir, environment: environment),
        machineKey: linuxMachineKey,
        log: log,
      );

  final Fs fs;
  final String dir;
  final List<int>? Function() machineKey;
  final Log? log;

  static const int maxFile = 4096;
  static final List<int> magic = ascii.encode('LBS1');
  static final List<int> _info = ascii.encode('reHLSW secret v1');

  /// `/etc/machine-id` or `/var/lib/dbus/machine-id` (16 or more characters) and the user name; null = none.
  static List<int>? linuxMachineKey() {
    for (final f in ['/etc/machine-id', '/var/lib/dbus/machine-id']) {
      try {
        final id = File(f).readAsStringSync().trim();
        if (id.length >= 16) return utf8.encode('$id|${Platform.environment['USER'] ?? ''}');
      } on FileSystemException {
        continue;
      }
    }
    return null;
  }

  static bool isWrapped(List<int> b) {
    if (b.length <= 4 + 16 + 12 + 16) return false;
    for (var i = 0; i < 4; i++) {
      if (b[i] != magic[i]) return false;
    }
    return true;
  }

  static List<int> _aadFor(String? name) => name == null ? magic : [...magic, 0, ...utf8.encode(name)];

  static Uint8List wrap(List<int> plain, List<int> ikm, {List<int>? salt, List<int>? nonce, String? name}) {
    final s = salt ?? randomBytes(16), n = nonce ?? randomBytes(12);
    final key = hkdfSha256(ikm, s, _info, 32);
    final ctTag = aesGcm(true, key, n, plain, _aadFor(name))!;
    final ct = ctTag.sublist(0, ctTag.length - 16), tag = ctTag.sublist(ctTag.length - 16);
    return Uint8List.fromList([...magic, ...s, ...n, ...tag, ...ct]);
  }

  /// The secret, or null when the data is damaged or belongs to another computer or user.
  static Uint8List? unwrap(List<int> b, List<int> ikm, {String? name}) {
    if (!isWrapped(b)) return null;
    final salt = b.sublist(4, 20), nonce = b.sublist(20, 32), tag = b.sublist(32, 48), ct = b.sublist(48);
    final key = hkdfSha256(ikm, salt, _info, 32);
    return aesGcm(false, key, nonce, [...ct, ...tag], _aadFor(name));
  }

  static final RegExp _unsafeName = RegExp(r'[^A-Za-z0-9._-]');

  /// Letters, digits, `.`, `-`, `_`, at most 120 characters, no leading `.` (the lossy name of older versions, still read).
  static String safeName(String name) {
    final t = name.length > 120 ? name.substring(0, 120) : name;
    final s = String.fromCharCodes(t.codeUnits.map((c) => RegExp(r'[A-Za-z0-9._-]').hasMatch(String.fromCharCode(c)) ? c : 0x5F));
    return s.isEmpty || s.startsWith('.') ? '_$s' : s;
  }

  /// The name itself when it is plain, else `h-` and the first 40 hex of its SHA-256 (no two names share a file, none leaves the folder).
  static String fileName(String name) {
    final safe = safeName(name);
    return safe == name ? safe : 'h-${sha256Hex(utf8.encode(name)).substring(0, 40)}';
  }

  static int _tmpSeq = 0;

  bool _canUseLegacyFallback(String oldPath, List<int>? ikm) {
    final onDisk = fs is IoFs;
    if (!fs.exists(oldPath)) return false;
    if (onDisk && FileSystemEntity.isLinkSync(oldPath)) return false;
    final size = fs.size(oldPath);
    if (size == null || size >= maxFile) return false;
    final bytes = fs.read(oldPath, max: maxFile - 1);
    if (bytes == null) return false;
    if (isWrapped(bytes)) {
      if (ikm == null) return false;
      final opened = unwrap(bytes, ikm);
      if (opened == null) return false;
      opened.fillRange(0, opened.length, 0);
      return true;
    }
    if (bytes.length >= 4 && bytes[0] == magic[0] && bytes[1] == magic[1] && bytes[2] == magic[2] && bytes[3] == magic[3]) {
      return false;
    }
    return true;
  }

  @override
  String get(String name) {
    if (dir.isEmpty) return '';
    final onDisk = fs is IoFs;
    if (onDisk && FileSystemEntity.isLinkSync(dir)) return '';
    var f = joinPath(dir, fileName(name));
    var usingFallback = false;
    if (!fs.exists(f) && _unsafeName.hasMatch(name)) {
      final legacy = joinPath(dir, safeName(name));
      if (legacy != f && fs.exists(legacy)) {
        f = legacy;
        usingFallback = true;
      }
    }
    if (onDisk && FileSystemEntity.isLinkSync(f)) return '';
    final size = fs.size(f);
    if (size == null || size >= maxFile) return '';
    final bytes = fs.read(f, max: maxFile - 1);
    final ikm = machineKey();
    if (bytes == null || ikm == null) return '';
    if (!isWrapped(bytes)) {
      // Truncated LBS1 envelope: never treat damaged ciphertext as legacy plaintext.
      if (bytes.length >= 4 && bytes[0] == magic[0] && bytes[1] == magic[1] && bytes[2] == magic[2] && bytes[3] == magic[3]) {
        return '';
      }
      // a plain file of an older version: read once, written back protected (X33)
      final plain = utf8.decode(bytes, allowMalformed: true).trim();
      if (plain.isNotEmpty) set(name, plain);
      return plain;
    }
    // Legacy safeName fallback only accepts unbound LBS1 files, never a distinct plain-named secret.
    final opened = usingFallback ? unwrap(bytes, ikm) : (unwrap(bytes, ikm, name: name) ?? unwrap(bytes, ikm));
    if (opened == null) return '';
    try {
      return utf8.decode(opened, allowMalformed: true);
    } finally {
      opened.fillRange(0, opened.length, 0);
    }
  }

  @override
  void set(String name, String value) {
    if (dir.isEmpty) return;
    final f = joinPath(dir, fileName(name));
    final onDisk = fs is IoFs;
    String? tmp;
    try {
      if (onDisk) {
        if (FileSystemEntity.isLinkSync(dir)) {
          log?.line('Secret: refused symbolic link directory');
          return;
        }
        if (FileSystemEntity.isLinkSync(f)) {
          log?.line('Secret: refused symbolic link file');
          return;
        }
      }
      if (value.isEmpty) {
        fs.delete(f);
        // Only remove a colliding legacy safeName file when it is an unbound legacy secret.
        if (_unsafeName.hasMatch(name)) {
          final old = joinPath(dir, safeName(name));
          if (old != f && _canUseLegacyFallback(old, machineKey())) fs.delete(old);
        }
        return;
      }
      final ikm = machineKey();
      if (ikm == null) {
        log?.line('Secret: no machine id, not remembered');
        return;
      }
      fs.mkdirs(dir);
      if (onDisk && FileSystemEntity.isLinkSync(dir)) {
        log?.line('Secret: refused symbolic link directory');
        return;
      }
      fs.setMode(dir, 0x1C0); // 700 on secrets directory
      final wrapped = wrap(utf8.encode(value), ikm, name: name);
      final tag = '${pid}_${++_tmpSeq}_${DateTime.now().microsecondsSinceEpoch}';
      final tmpPath = joinPath(dir, '.${fileName(name)}.$tag.tmp');
      if (onDisk && FileSystemEntity.isLinkSync(tmpPath)) {
        log?.line('Secret: refused symbolic link temp file');
        return;
      }
      tmp = tmpPath;
      fs.write(tmpPath, const []);
      fs.setMode(tmpPath, 0x180); // 600 before the secret is in it
      fs.write(tmpPath, wrapped);
      if (onDisk && FileSystemEntity.isLinkSync(f)) {
        log?.line('Secret: refused symbolic link file');
        return;
      }
      fs.move(tmpPath, f, overwrite: true);
      tmp = null;
      if (_unsafeName.hasMatch(name)) {
        final old = joinPath(dir, safeName(name));
        if (old != f && _canUseLegacyFallback(old, ikm)) fs.delete(old);
      }
    } on Object catch (e) {
      log?.line('Secret: $e');
    } finally {
      if (tmp != null) {
        try {
          if (fs.exists(tmp)) fs.delete(tmp);
        } on Object {
          // best effort temp cleanup
        }
      }
    }
  }
}

/// The old plain `steam.key` setting: moved into the store once, then cleared (13 keys, 16 X33).
bool migratePlainSteamKey(Map<String, String> ini, SecretStore store) {
  final plain = ini['steam.key'] ?? '';
  if (plain.isEmpty) return false;
  store.set(SecretNames.steamKey, plain);
  if (store.get(SecretNames.steamKey) != plain) return false;
  ini['steam.key'] = '';
  return true;
}
