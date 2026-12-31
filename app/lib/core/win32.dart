import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:rehlsw_core/rehlsw_core.dart'
    show JobObject, isUniqueSteamExeRunning, matchesProcessName, sharedSteamProcessNames;

/// Windows parts the join needs: the open file dialog, a job object per started game, the running program names,
/// the rehlsw:// registration. Every call bounded; nothing runs through a command shell.
abstract final class Win32 {
  static final DynamicLibrary _k32 = DynamicLibrary.open('kernel32.dll');

  /// "Show animations in Windows" is off (SPI_GETCLIENTAREAANIMATION, 13 S56b); false when it cannot be read.
  static bool animationsOff() {
    try {
      final spi = DynamicLibrary.open('user32.dll')
          .lookupFunction<Int32 Function(Uint32, Uint32, Pointer<Int32>, Uint32), int Function(int, int, Pointer<Int32>, int)>('SystemParametersInfoW');
      final on = calloc<Int32>();
      try {
        return spi(0x1042, 0, on, 0) != 0 && on.value == 0;
      } finally {
        calloc.free(on);
      }
    } on Object {
      return false;
    }
  }

  /// Longest path the file dialog returns (characters).
  static const int maxPath = 1024;

  static List<String>? _fontSink;

  static int _onFont(Pointer<Uint8> lf, Pointer<Uint8> tm, int type, int lparam) {
    final sink = _fontSink;
    if (sink == null || sink.length >= 4000) {
      return 0; // stop
    }
    // LOGFONTW.lfFaceName: 32 UTF-16 units at byte 28, zero ended
    final face = (lf + 28).cast<Uint16>();
    var n = 0;
    while (n < 32 && face[n] != 0) {
      n++;
    }
    sink.add(String.fromCharCodes(face.asTypedList(n)));
    return 1;
  }

  /// Font family names of the system (EnumFontFamiliesExW, every charset); raw, cleaned by the caller.
  static List<String> fontFamilies() {
    final user = DynamicLibrary.open('user32.dll');
    final gdi = DynamicLibrary.open('gdi32.dll');
    final getDc = user.lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GetDC');
    final releaseDc = user.lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>('ReleaseDC');
    final enumFonts = gdi.lookupFunction<
        Int32 Function(IntPtr, Pointer<Uint8>, Pointer<NativeFunction<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Uint32, IntPtr)>>, IntPtr, Uint32),
        int Function(int, Pointer<Uint8>, Pointer<NativeFunction<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Uint32, IntPtr)>>, int, int)>('EnumFontFamiliesExW');
    final out = <String>[];
    final dc = getDc(0);
    if (dc == 0) {
      return const <String>[];
    }
    final lf = calloc<Uint8>(92); // LOGFONTW: lfCharSet (byte 23) DEFAULT_CHARSET, empty face name = every family
    try {
      lf[23] = 1;
      _fontSink = out;
      enumFonts(dc, lf, Pointer.fromFunction<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Uint32, IntPtr)>(_onFont, 0), 0, 0);
    } finally {
      _fontSink = null;
      releaseDc(0, dc);
      calloc.free(lf);
    }
    return out;
  }

  /// File dialog filter of pictures (Change icon...).
  static const String imageFilter = 'Pictures (*.ico, *.png, *.bmp, *.jpg, *.gif)\u0000*.ico;*.png;*.bmp;*.jpg;*.jpeg;*.gif\u0000\u0000';

  /// A full screen program or presentation is in front (SHQueryUserNotificationState: busy, D3D full screen, presentation).
  static bool fullscreenBusy() {
    if (!Platform.isWindows) {
      return false;
    }
    try {
      final q = DynamicLibrary.open('shell32.dll').lookupFunction<Int32 Function(Pointer<Int32>), int Function(Pointer<Int32>)>('SHQueryUserNotificationState');
      final st = calloc<Int32>();
      try {
        return q(st) == 0 && st.value >= 2 && st.value <= 4;
      } finally {
        calloc.free(st);
      }
    } on Object {
      return false;
    }
  }

  /// Free bytes for the caller on the drive of [path] (the nearest existing folder above it); null when not known.
  static int? freeBytes(String path) {
    if (!Platform.isWindows || path.trim().isEmpty) {
      return null;
    }
    var p = path.trim();
    for (var i = 0; i < 64 && !Directory(p).existsSync(); i++) {
      final up = File(p).parent.path;
      if (up == p) {
        return null;
      }
      p = up;
    }
    final f = _k32.lookupFunction<Int32 Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>), int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)>(
      'GetDiskFreeSpaceExW',
    );
    final w = p.toNativeUtf16();
    final free = calloc<Uint64>();
    try {
      return f(w, free, nullptr, nullptr) == 0 ? null : free.value;
    } finally {
      calloc
        ..free(w)
        ..free(free);
    }
  }

  /// SHBrowseForFolderW: one folder; null when cancelled.
  static String? pickFolder(String title) {
    if (!Platform.isWindows) {
      return null;
    }
    final shell = DynamicLibrary.open('shell32.dll');
    final browse = shell.lookupFunction<IntPtr Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('SHBrowseForFolderW');
    final path = shell.lookupFunction<Int32 Function(IntPtr, Pointer<Utf16>), int Function(int, Pointer<Utf16>)>('SHGetPathFromIDListW');
    final free = DynamicLibrary.open('ole32.dll').lookupFunction<Void Function(IntPtr), void Function(int)>('CoTaskMemFree');
    // BROWSEINFOW (x64): hwndOwner 0, pidlRoot 8, pszDisplayName 16, lpszTitle 24, ulFlags 32, lpfn 40, lParam 48, iImage 56
    final bi = calloc<Uint8>(64);
    final name = calloc<Uint16>(260);
    final out = calloc<Uint16>(maxPath);
    final t = title.toNativeUtf16();
    try {
      (bi + 16).cast<IntPtr>().value = name.address;
      (bi + 24).cast<IntPtr>().value = t.address;
      // BIF_RETURNONLYFSDIRS | BIF_NEWDIALOGSTYLE
      (bi + 32).cast<Uint32>().value = 0x0001 | 0x0040;
      final pidl = browse(bi);
      if (pidl == 0) {
        return null;
      }
      try {
        return path(pidl, out.cast<Utf16>()) == 0 ? null : out.cast<Utf16>().toDartString();
      } finally {
        free(pidl);
      }
    } finally {
      calloc
        ..free(bi)
        ..free(name)
        ..free(out)
        ..free(t);
    }
  }

  /// [pickExe] owned by the window [owner] (13 S52i): the dialog disables that window, and only it, until it closes.
  /// Runs in a helper isolate (its own thread, made a COM apartment for the shell parts of the dialog) so the UI
  /// thread of every other window goes on.
  static String? pickExeOwned(String title, int owner, {String? filter}) {
    if (!Platform.isWindows) {
      return null;
    }
    final ole = DynamicLibrary.open('ole32.dll');
    final init = ole.lookupFunction<Int32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('CoInitializeEx');
    final uninit = ole.lookupFunction<Void Function(), void Function()>('CoUninitialize');
    // COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE; S_OK or S_FALSE must be balanced, another mode is left alone
    final hr = init(nullptr, 0x2 | 0x4);
    try {
      return pickExe(title, filter: filter, owner: owner);
    } finally {
      if (hr == 0 || hr == 1) {
        uninit();
      }
    }
  }

  /// GetOpenFileNameW for one program file ([filter]: another kind of file); null when cancelled. [owner]: the window
  /// the dialog belongs to (0: none).
  static String? pickExe(String title, {String folder = '', String? filter, int owner = 0}) {
    if (!Platform.isWindows) {
      return null;
    }
    final comdlg = DynamicLibrary.open('comdlg32.dll');
    final open = comdlg.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('GetOpenFileNameW');
    // OPENFILENAMEW (x64): 152 bytes.
    const size = 152;
    final ofn = calloc<Uint8>(size);
    final buf = calloc<Uint16>(maxPath + 1);
    final filterText = (filter ?? 'Programs (*.exe)\u0000*.exe\u0000All files\u0000*.*\u0000\u0000').toNativeUtf16();
    final t = title.toNativeUtf16();
    final dir = folder.toNativeUtf16();
    try {
      void p64(int off, int v) => (ofn + off).cast<IntPtr>().value = v;
      void u32(int off, int v) => (ofn + off).cast<Uint32>().value = v;
      u32(0, size); // lStructSize
      if (owner != 0) {
        p64(8, owner); // hwndOwner
      }
      p64(24, filterText.address); // lpstrFilter
      u32(44, 1); // nFilterIndex
      p64(48, buf.address); // lpstrFile
      u32(56, maxPath); // nMaxFile
      if (folder.isNotEmpty) {
        p64(80, dir.address); // lpstrInitialDir
      }
      p64(88, t.address); // lpstrTitle
      // OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR | OFN_DONTADDTORECENT
      u32(96, 0x1000 | 0x800 | 0x8 | 0x2000000);
      if (open(ofn) == 0) {
        return null;
      }
      return buf.cast<Utf16>().toDartString();
    } finally {
      calloc
        ..free(ofn)
        ..free(buf)
        ..free(filterText)
        ..free(t)
        ..free(dir);
    }
  }

  /// GetSaveFileNameW for saving a file (list export, history export); null when cancelled.
  static String? pickSaveFile(String title, {String folder = '', String defaultName = '', String? filter, int owner = 0}) {
    if (!Platform.isWindows) {
      return null;
    }
    final comdlg = DynamicLibrary.open('comdlg32.dll');
    final save = comdlg.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('GetSaveFileNameW');
    const size = 152;
    final ofn = calloc<Uint8>(size);
    final buf = calloc<Uint16>(maxPath + 1);
    final filterText = (filter ?? 'Text (*.txt)\u0000*.txt\u0000CSV (*.csv)\u0000*.csv\u0000JSON (*.json)\u0000*.json\u0000SSLF (*.sslf)\u0000*.sslf\u0000All files\u0000*.*\u0000\u0000').toNativeUtf16();
    final t = title.toNativeUtf16();
    final dir = folder.toNativeUtf16();
    try {
      final units = defaultName.codeUnits;
      final n = units.length < maxPath ? units.length : maxPath;
      for (var i = 0; i < n; i++) {
        buf[i] = units[i];
      }
      buf[n] = 0;
      void p64(int off, int v) => (ofn + off).cast<IntPtr>().value = v;
      void u32(int off, int v) => (ofn + off).cast<Uint32>().value = v;
      u32(0, size);
      if (owner != 0) {
        p64(8, owner);
      }
      p64(24, filterText.address);
      u32(44, 1);
      p64(48, buf.address);
      u32(56, maxPath);
      if (folder.isNotEmpty) {
        p64(80, dir.address);
      }
      p64(88, t.address);
      // OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR | OFN_DONTADDTORECENT
      u32(96, 0x2 | 0x800 | 0x8 | 0x2000000);
      if (save(ofn) == 0) {
        return null;
      }
      return buf.cast<Utf16>().toDartString();
    } finally {
      calloc
        ..free(ofn)
        ..free(buf)
        ..free(filterText)
        ..free(t)
        ..free(dir);
    }
  }

  /// A job object with the process in it (J12): no limits, breakaway allowed, never kills on close. Null when it failed.
  static WinJob? jobFor(int pid) {
    if (!Platform.isWindows) {
      return null;
    }
    final create = _k32.lookupFunction<IntPtr Function(Pointer<Void>, Pointer<Utf16>), int Function(Pointer<Void>, Pointer<Utf16>)>('CreateJobObjectW');
    final setInfo = _k32.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Uint8>, Uint32), int Function(int, int, Pointer<Uint8>, int)>(
      'SetInformationJobObject',
    );
    final openP = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
    final assign = _k32.lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>('AssignProcessToJobObject');
    final close = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
    final job = create(nullptr, nullptr);
    if (job == 0) {
      return null;
    }
    // JOBOBJECT_EXTENDED_LIMIT_INFORMATION (144 bytes): LimitFlags at 16 = JOB_OBJECT_LIMIT_BREAKAWAY_OK (0x800).
    final info = calloc<Uint8>(144);
    (info + 16).cast<Uint32>().value = 0x800;
    setInfo(job, 9, info, 144);
    calloc.free(info);
    // PROCESS_SET_QUOTA | PROCESS_TERMINATE (needed by AssignProcessToJobObject)
    final h = openP(0x0100 | 0x0001, 0, pid);
    if (h == 0 || assign(job, h) == 0) {
      if (h != 0) {
        close(h);
      }
      close(job);
      return null;
    }
    close(h);
    return WinJob(job);
  }

  /// Names (without .exe) of the running programs, lower case.
  static Set<String> runningNames() {
    final out = <String>{};
    if (!Platform.isWindows) {
      return out;
    }
    final snap = _k32.lookupFunction<IntPtr Function(Uint32, Uint32), int Function(int, int)>('CreateToolhelp32Snapshot');
    final first = _k32.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>('Process32FirstW');
    final next = _k32.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>('Process32NextW');
    final close = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
    final h = snap(0x2, 0);
    if (h == -1 || h == 0) {
      return out;
    }
    // PROCESSENTRY32W (x64): 568 bytes, szExeFile at 44.
    final e = calloc<Uint8>(568);
    e.cast<Uint32>().value = 568;
    try {
      var ok = first(h, e);
      for (var i = 0; ok != 0 && i < 10000; i++) {
        var n = (e + 44).cast<Utf16>().toDartString().toLowerCase();
        if (n.endsWith('.exe')) {
          n = n.substring(0, n.length - 4);
        }
        out.add(n);
        ok = next(h, e);
      }
    } finally {
      calloc.free(e);
      close(h);
    }
    return out;
  }

  /// The shell's item id list of [path] (ILCreateFromPathW), with its 2 byte end; null when the shell does not know it.
  static List<int>? itemIdList(String path) {
    if (!Platform.isWindows || path.isEmpty || path.length > maxPath) {
      return null;
    }
    final shell = DynamicLibrary.open('shell32.dll');
    final create = shell.lookupFunction<Pointer<Uint8> Function(Pointer<Utf16>), Pointer<Uint8> Function(Pointer<Utf16>)>('ILCreateFromPathW');
    final size = shell.lookupFunction<Uint32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('ILGetSize');
    final free = shell.lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('ILFree');
    final p = path.toNativeUtf16();
    try {
      final id = create(p);
      if (id == nullptr) {
        return null;
      }
      try {
        final n = size(id);
        return n < 2 || n > 0xfff0 ? null : List<int>.of(id.asTypedList(n));
      } finally {
        free(id);
      }
    } finally {
      calloc.free(p);
    }
  }

  /// The user's desktop folder (SHGetKnownFolderPath, FOLDERID_Desktop: follows a moved desktop); null elsewhere or on error.
  static String? desktopDir() {
    if (!Platform.isWindows) {
      return null;
    }
    final shell = DynamicLibrary.open('shell32.dll');
    final ole = DynamicLibrary.open('ole32.dll');
    final get = shell.lookupFunction<Int32 Function(Pointer<Uint8>, Uint32, IntPtr, Pointer<Pointer<Utf16>>), int Function(Pointer<Uint8>, int, int, Pointer<Pointer<Utf16>>)>(
      'SHGetKnownFolderPath',
    );
    final free = ole.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('CoTaskMemFree');
    // {B4BFCC3A-DB2C-424C-B029-7FE99A87C641}
    const guid = <int>[0x3A, 0xCC, 0xBF, 0xB4, 0x2C, 0xDB, 0x4C, 0x42, 0xB0, 0x29, 0x7F, 0xE9, 0x9A, 0x87, 0xC6, 0x41];
    final id = calloc<Uint8>(16);
    final out = calloc<Pointer<Utf16>>();
    try {
      for (var i = 0; i < 16; i++) {
        id[i] = guid[i];
      }
      if (get(id, 0, 0, out) != 0 || out.value == nullptr) {
        return null;
      }
      final u = out.value.cast<Uint16>();
      var n = 0;
      while (n < maxPath && u[n] != 0) {
        n++;
      }
      final s = out.value.toDartString(length: n);
      free(out.value.cast());
      return s.isEmpty ? null : s;
    } finally {
      calloc.free(id);
      calloc.free(out);
    }
  }

  static const int _hkeyCurrentUser = -2147483647; // 0x80000001 signed 32-bit
  static const int _keyWrite = 0x20006;
  static const int _regSz = 1;
  static const int _rrfRtRegSz = 0x00000002;
  static const int _rrfRtRegExpandSz = 0x00000004;
  static const int _rrfRtRegDword = 0x00000010;
  static const int _rrfNoExpand = 0x10000000;

  /// RegGetValueW flags used when reading HKCU string values (RRF_NOEXPAND is required alongside RRF_RT_REG_EXPAND_SZ).
  static const int hkcuReadFlags = _rrfRtRegSz | _rrfRtRegExpandSz | _rrfNoExpand;

  static int? _readHkcuDword(String subKey, String valueName) {
    if (!Platform.isWindows) {
      return null;
    }
    try {
      final adv = DynamicLibrary.open('advapi32.dll');
      final getVal = adv.lookupFunction<
          Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>),
          int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>)>('RegGetValueW');
      final sub = subKey.toNativeUtf16();
      final val = valueName.toNativeUtf16();
      final out = calloc<Uint32>();
      final size = calloc<Uint32>()..value = 4;
      try {
        if (getVal(_hkeyCurrentUser, sub, val, _rrfRtRegDword, nullptr, out.cast(), size) != 0 || size.value != 4) {
          return null;
        }
        return out.value;
      } finally {
        calloc
          ..free(sub)
          ..free(val)
          ..free(out)
          ..free(size);
      }
    } on Object {
      return null;
    }
  }

  static bool _isPidAlive(int pid) {
    if (!Platform.isWindows || pid <= 0) {
      return false;
    }
    try {
      final openP = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
      final getExit = _k32.lookupFunction<Int32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetExitCodeProcess');
      final close = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
      // PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
      final h = openP(0x1000, 0, pid);
      if (h == 0) {
        return false;
      }
      final code = calloc<Uint32>();
      try {
        // STILL_ACTIVE = 259
        return getExit(h, code) != 0 && code.value == 259;
      } finally {
        calloc.free(code);
        close(h);
      }
    } on Object {
      return false;
    }
  }

  /// Exact per-AppID running check via Steam's HKCU registry keys (`Apps\<appId>\Running` and `RunningAppID`),
  /// verified against live Steam and unique game process state so stale registry flags never trigger a false
  /// warm start. Returns null when Steam registry state is unavailable.
  static bool? isSteamAppRunning(
    int appId, {
    String exePath = '',
    int? Function(String subKey, String valueName)? readDword,
    bool Function(int pid)? isPidAlive,
    Set<String> Function()? runningProcessNames,
  }) {
    if (appId <= 0) {
      return false;
    }
    final reader = readDword ?? (Platform.isWindows ? _readHkcuDword : null);
    if (reader == null) {
      return null;
    }
    final appRunning = reader('Software\\Valve\\Steam\\Apps\\$appId', 'Running');
    final activeApp = reader(r'Software\Valve\Steam', 'RunningAppID');
    final steamPid = reader(r'Software\Valve\Steam\ActiveProcess', 'pid');
    if (appRunning == null && activeApp == null && steamPid == null) {
      return null;
    }
    // Explicit Apps\<appId>\Running == 0 overrides a stale RunningAppID.
    if (appRunning == 0) {
      return false;
    }
    final regClaimsRunning = appRunning == 1 || activeApp == appId;
    if (!regClaimsRunning) {
      return false;
    }

    final liveWindows = readDword == null && Platform.isWindows;
    final pidChecker = isPidAlive ?? (liveWindows ? _isPidAlive : null);
    final procReader = runningProcessNames ?? (liveWindows ? runningNames : null);
    Set<String>? cachedProcs;
    Set<String> procs() => cachedProcs ??= procReader!();

    var steamAlive = true;
    if (steamPid == 0) {
      steamAlive = false;
    } else if (steamPid != null && steamPid > 0) {
      if (pidChecker != null) {
        steamAlive = pidChecker(steamPid);
      }
      if (steamAlive && procReader != null) {
        steamAlive = procs().any((p) => matchesProcessName(p, 'steam.exe'));
      }
    } else if (procReader != null) {
      steamAlive = procs().any((p) => matchesProcessName(p, 'steam.exe'));
    }
    if (!steamAlive) {
      return false;
    }

    final cleanExe = exePath.trim();
    if (cleanExe.isNotEmpty && procReader != null) {
      final base = cleanExe.replaceAll(r'\', '/').split('/').last.toLowerCase();
      final stem = base.endsWith('.exe') ? base.substring(0, base.length - 4) : base;
      final isShared = base.isEmpty ||
          sharedSteamProcessNames.contains(base) ||
          sharedSteamProcessNames.contains(stem);
      if (!isShared) {
        return isUniqueSteamExeRunning(cleanExe, procs());
      }
    }
    return true;
  }

  static String? _readHkcuDefault(String subKey) {
    final adv = DynamicLibrary.open('advapi32.dll');
    final getVal = adv.lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>),
        int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>)>('RegGetValueW');
    final sub = subKey.toNativeUtf16();
    final size = calloc<Uint32>();
    final type = calloc<Uint32>();
    try {
      if (getVal(_hkeyCurrentUser, sub, nullptr, hkcuReadFlags, type, nullptr, size) != 0 || size.value == 0 || size.value > 8192) {
        return null;
      }
      final units = (size.value ~/ 2) + 1;
      final buf = calloc<Uint16>(units);
      try {
        if (getVal(_hkeyCurrentUser, sub, nullptr, hkcuReadFlags, type, buf.cast(), size) != 0) {
          return null;
        }
        return buf.cast<Utf16>().toDartString();
      } finally {
        calloc.free(buf);
      }
    } finally {
      calloc
        ..free(sub)
        ..free(size)
        ..free(type);
    }
  }

  static bool _writeHkcuString(String subKey, String? valueName, String data) {
    final adv = DynamicLibrary.open('advapi32.dll');
    final createKey = adv.lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>, Uint32, Pointer<Utf16>, Uint32, Uint32, Pointer<Void>, Pointer<IntPtr>, Pointer<Uint32>),
        int Function(int, Pointer<Utf16>, int, Pointer<Utf16>, int, int, Pointer<Void>, Pointer<IntPtr>, Pointer<Uint32>)>('RegCreateKeyExW');
    final setVal = adv.lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>, Uint32, Uint32, Pointer<Uint8>, Uint32),
        int Function(int, Pointer<Utf16>, int, int, Pointer<Uint8>, int)>('RegSetValueExW');
    final closeKey = adv.lookupFunction<Int32 Function(IntPtr), int Function(int)>('RegCloseKey');
    final sub = subKey.toNativeUtf16();
    final valName = valueName == null ? nullptr : valueName.toNativeUtf16();
    final valData = data.toNativeUtf16();
    final hKey = calloc<IntPtr>();
    try {
      if (createKey(_hkeyCurrentUser, sub, 0, nullptr, 0, _keyWrite, nullptr, hKey, nullptr) != 0) {
        return false;
      }
      try {
        final byteLen = (data.length + 1) * 2;
        return setVal(hKey.value, valName, 0, _regSz, valData.cast<Uint8>(), byteLen) == 0;
      } finally {
        closeKey(hKey.value);
      }
    } finally {
      calloc
        ..free(sub)
        ..free(valData)
        ..free(hKey);
      if (valName != nullptr) {
        calloc.free(valName);
      }
    }
  }

  static bool _deleteHkcuTree(String subKey) {
    final adv = DynamicLibrary.open('advapi32.dll');
    final delTree = adv.lookupFunction<Int32 Function(IntPtr, Pointer<Utf16>), int Function(int, Pointer<Utf16>)>('RegDeleteTreeW');
    final sub = subKey.toNativeUtf16();
    try {
      return delTree(_hkeyCurrentUser, sub) == 0;
    } finally {
      calloc.free(sub);
    }
  }

  /// True when a registry command value (`"C:\...\rehlsw.exe" "%1"`) opens [exe] (case and slashes aside).
  static bool _commandOpensExe(String cmd, String exe) {
    final m = RegExp(r'^"([^"]+)"').firstMatch(cmd.trim());
    if (m == null || exe.isEmpty) {
      return false;
    }
    String norm(String p) => p.replaceAll('/', r'\').toLowerCase();
    return norm(m.group(1)!) == norm(exe);
  }

  /// Read-only check: true when HKCU\Software\Classes\rehlsw\shell\open\command opens [exe].
  static bool isSchemeRegistered(String exe) {
    if (!Platform.isWindows || exe.isEmpty) {
      return false;
    }
    try {
      final cmd = _readHkcuDefault(r'Software\Classes\rehlsw\shell\open\command');
      return cmd != null && _commandOpensExe(cmd, exe);
    } on Object {
      return false;
    }
  }

  /// `links.register` = 0 (16 X71a): removes HKCU\Software\Classes\rehlsw via advapi32.dll when its command opens [exe];
  /// never spawns reg.exe. Returns true when removed.
  static Future<bool> unregisterScheme(String exe, {bool userAction = false}) async {
    if (!Platform.isWindows || exe.isEmpty) {
      return false;
    }
    try {
      final cmd = _readHkcuDefault(r'Software\Classes\rehlsw\shell\open\command');
      if (cmd == null || !_commandOpensExe(cmd, exe)) {
        return false;
      }
      if (!userAction) {
        return false;
      }
      return _deleteHkcuTree(r'Software\Classes\rehlsw');
    } on Object {
      return false;
    }
  }

  /// The output of `reg query ...\shell\open\command /ve` names [exe] as the program (case and slashes aside).
  static bool schemeOpens(String regQuery, String exe) {
    final m = RegExp(r'REG_(?:EXPAND_)?SZ\s+"([^"]+)"').firstMatch(regQuery);
    if (m == null || exe.isEmpty) {
      return false;
    }
    String n(String p) => p.replaceAll('/', r'\').toLowerCase();
    return n(m.group(1)!) == n(exe);
  }

  /// Registers HKCU\Software\Classes\rehlsw via direct advapi32.dll Win32 APIs (never spawns reg.exe).
  /// Silent startup calls ([userAction] = false) are a no-op; registration happens only on explicit user opt-in
  /// or via the Windows installer task.
  static Future<bool> registerScheme(String exe, {bool userAction = false}) async {
    if (!Platform.isWindows || !userAction || exe.isEmpty || exe.contains('"')) {
      return false;
    }
    try {
      final wantCmd = '"$exe" "%1"';
      final current = _readHkcuDefault(r'Software\Classes\rehlsw\shell\open\command');
      if (current != null && _commandOpensExe(current, exe)) {
        return true;
      }
      return _writeHkcuString(r'Software\Classes\rehlsw', null, 'URL:reHLSW link') &&
          _writeHkcuString(r'Software\Classes\rehlsw', 'URL Protocol', '') &&
          _writeHkcuString(r'Software\Classes\rehlsw\shell\open\command', null, wantCmd);
    } on Object {
      return false;
    }
  }
}

/// A job object of a started game.
class WinJob implements JobObject {
  WinJob(this._handle);
  int _handle;
  static final DynamicLibrary _k32 = DynamicLibrary.open('kernel32.dll');

  @override
  int activeProcesses() {
    if (_handle == 0) {
      return 0;
    }
    final q = _k32.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Uint8>, Uint32, Pointer<Uint32>), int Function(int, int, Pointer<Uint8>, int, Pointer<Uint32>)>(
      'QueryInformationJobObject',
    );
    // JOBOBJECT_BASIC_ACCOUNTING_INFORMATION: ActiveProcesses at 40.
    final info = calloc<Uint8>(48);
    try {
      return q(_handle, 1, info, 48, nullptr) == 0 ? 0 : (info + 40).cast<Uint32>().value;
    } finally {
      calloc.free(info);
    }
  }

  @override
  void close() {
    if (_handle != 0) {
      _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle')(_handle);
      _handle = 0;
    }
  }
}
