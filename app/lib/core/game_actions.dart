import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' show isDeviceName;

import 'desktop.dart';
import 'linux_runner.dart' show LinuxRunner, linuxChildProcessEnv;

/// File system and process parts of the game menu (05 L28): real ones on Windows, fakes in tests.
class GameActionSys {
  GameActionSys({required this.isDir, required this.exists, required this.write, required this.start, required this.desktop, this.idList});

  /// The shell's item id list of a path (Windows); null: the link holds the link info only.
  final List<int>? Function(String path)? idList;

  final bool Function(String path) isDir;
  final bool Function(String path) exists;
  final void Function(String path, List<int> bytes) write;

  /// Starts a program with its arguments as a list (never one shell string).
  final Future<void> Function(String exe, List<String> args) start;

  /// The user's desktop folder; null when not known.
  final String? Function() desktop;

  static GameActionSys real() => GameActionSys(
    isDir: (p) => p.isNotEmpty && Directory(p).existsSync(),
    exists: (p) => File(p).existsSync() || Directory(p).existsSync(),
    write: (p, b) => File(p).writeAsBytesSync(b, flush: true),
    start: (exe, args) async {
      final childEnv = linuxChildProcessEnv();
      await Process.start(
        exe,
        args,
        environment: childEnv.environment,
        includeParentEnvironment: childEnv.includeParentEnvironment,
        mode: ProcessStartMode.detached,
      );
    },
    desktop: () => DesktopPlatform.current.desktopDir(),
    idList: (p) => DesktopPlatform.current.itemIdList(p),
  );
}

/// The system parts the menu uses (tests set fakes).
GameActionSys gameActionSys = GameActionSys.real();

/// The folder of a library game: its working folder, else the folder of its program.
String gameFolder(LibraryEntry e) {
  if (e.workingDirectory.isNotEmpty) {
    return e.workingDirectory;
  }
  final p = DesktopPlatform.current.isWindows ? e.exePath.replaceAll('/', r'\') : e.exePath;
  final b = p.lastIndexOf(r'\');
  final f = p.lastIndexOf('/');
  final i = b > f ? b : f;
  return i > 0 ? p.substring(0, i) : '';
}

/// "Open game folder": Explorer at the game's folder when it is an existing folder. The note to show.
Future<String> openGameFolder(LibraryEntry e, GameActionSys sys) async {
  final dir = gameFolder(e);
  if (dir.isEmpty || !sys.isDir(dir)) {
    return 'The game folder does not exist.';
  }
  await sys.start(DesktopPlatform.current.folderOpener, <String>[cliPath(dir)]);
  return '';
}

String _clampUtf16(String s, int maxLen) {
  if (s.length <= maxLen) {
    return s;
  }
  var cut = maxLen;
  final last = s.codeUnitAt(cut - 1);
  if (last >= 0xD800 && last <= 0xDBFF) {
    cut--;
  }
  return s.substring(0, cut);
}

/// A file name from a game title: no characters Windows does not take, no leading or trailing dots and blanks, at most 80.
String shortcutName(String title) {
  var s = title.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ').replaceAll(RegExp(r' +'), ' ').trim();
  s = s.replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (s.length > 80) {
    s = _clampUtf16(s, 80).trimRight();
    s = s.replaceAll(RegExp(r'[. ]+$'), '');
  }
  if (s.isEmpty) {
    return 'Game';
  }
  if (isDeviceName(s)) {
    final prefixed = 'Game $s';
    s = _clampUtf16(prefixed, 80).trimRight();
    s = s.replaceAll(RegExp(r'[. ]+$'), '');
  }
  return s;
}

/// The first free "NAME.lnk", "NAME (2).lnk" ... in [dir]: an existing file is never overwritten.
String? freeShortcutPath(String dir, String name, bool Function(String path) exists, {String ext = 'lnk'}) {
  final sep = dir.contains('/') && !dir.contains(r'\') ? '/' : r'\';
  final cleanDir = dir.endsWith(sep) ? dir.substring(0, dir.length - 1) : dir;
  for (var n = 1; n <= 99; n++) {
    final p = '$cleanDir$sep${n == 1 ? name : '$name ($n)'}.$ext';
    if (!exists(p)) {
      return p;
    }
  }
  return null;
}

/// A Windows shell link (MS-SHLLINK) to [target] with [args], [workDir] and the target's icon: the shell's item id list
/// of the target ([idList], from ILCreateFromPathW, with its 2 byte end) when given, link info with the local path (ANSI
/// and Unicode), the strings in Unicode.
Uint8List shellLink({required String target, String args = '', String workDir = '', List<int>? idList}) {
  final b = BytesBuilder();
  void u32(int v) => b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u16(int v) => b.add((ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List());
  List<int> utf16z(String s) => <int>[
    for (final c in s.codeUnits) ...<int>[c & 0xff, c >> 8],
    0,
    0,
  ];
  List<int> ansiz(String s) => <int>[for (final c in s.codeUnits) c < 0x80 ? c : 0x3f, 0];
  void str(String s) {
    final t = s.length > 0x7fff ? s.substring(0, 0x7fff) : s;
    u16(t.length);
    for (final c in t.codeUnits) {
      u16(c);
    }
  }

  // header: HasLinkInfo, HasWorkingDir, HasArguments, HasIconLocation, IsUnicode
  var flags = 0x02 | 0x40 | 0x80;
  if (idList != null && idList.length >= 2 && idList.length < 0xffff) flags |= 0x01;
  if (workDir.isNotEmpty) flags |= 0x10;
  if (args.isNotEmpty) flags |= 0x20;
  u32(0x4C);
  b.add(const <int>[0x01, 0x14, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]);
  u32(flags);
  u32(0x20);
  b.add(Uint8List(24));
  u32(0);
  u32(0);
  u32(1);
  u16(0);
  u16(0);
  u32(0);
  u32(0);
  if (flags & 0x01 != 0) {
    u16(idList!.length);
    b.add(idList);
  }
  // link info: volume id (fixed drive, empty label), local base path, empty suffix, the Unicode forms
  final volume = <int>[
    ...(ByteData(16)
          ..setUint32(0, 17, Endian.little)
          ..setUint32(4, 3, Endian.little)
          ..setUint32(8, 0, Endian.little)
          ..setUint32(12, 0x10, Endian.little))
        .buffer
        .asUint8List(),
    0,
  ];
  final base = ansiz(target), suffix = <int>[0], baseU = utf16z(target), suffixU = <int>[0, 0];
  const headerSize = 0x24;
  final volumeAt = headerSize, baseAt = volumeAt + volume.length, suffixAt = baseAt + base.length;
  final baseUAt = suffixAt + suffix.length, suffixUAt = baseUAt + baseU.length;
  final size = suffixUAt + suffixU.length;
  u32(size);
  u32(headerSize);
  u32(1);
  u32(volumeAt);
  u32(baseAt);
  u32(0);
  u32(suffixAt);
  u32(baseUAt);
  u32(suffixUAt);
  b
    ..add(volume)
    ..add(base)
    ..add(suffix)
    ..add(baseU)
    ..add(suffixU);
  // string data in the order of the format
  if (workDir.isNotEmpty) str(workDir);
  if (args.isNotEmpty) str(args);
  str(target);
  // terminal block
  u32(0);
  return b.toBytes();
}

/// "Add desktop shortcut" (05 L28, 07 J10h): a shortcut on the desktop that starts what Launch starts ([plan], the one
/// planned start): a shell link to the program with its launch options and folder, or an internet shortcut with the
/// Steam link, under a free name. The note to show.
String addDesktopShortcut(StartPlan plan, String title, GameActionSys sys, {LinuxRunner? linuxRunner}) {
  if (!plan.canStart) {
    return plan.reason;
  }
  final spec = plan.spec;
  final isLinux = DesktopPlatform.current.isLinux;
  final isLinuxWine = isLinux && spec != null && spec.file == 'wine';
  final targetExe = isLinuxWine ? (spec.args.isNotEmpty ? spec.args.first : '') : (spec?.file ?? '');
  if (spec != null && (targetExe.isEmpty || !sys.exists(targetExe))) {
    return 'The game program does not exist.';
  }
  final desk = sys.desktop();
  if (desk == null || !sys.isDir(desk)) {
    return 'The desktop folder was not found.';
  }
  final ext = isLinux ? 'desktop' : (spec == null ? 'url' : 'lnk');
  final path = freeShortcutPath(desk, shortcutName(title), sys.exists, ext: ext);
  if (path == null) {
    return 'Too many shortcuts of this game on the desktop. Delete one, then try again.';
  }
  try {
    final List<int> data;
    if (isLinux) {
      final String exec;
      if (spec == null) {
        exec = 'xdg-open ${_desktopExecArg(plan.url)}';
      } else if (isLinuxWine) {
        final resolved = (linuxRunner ?? LinuxRunner()).resolve(
          exePath: targetExe,
          gameArgs: spec.args.skip(1).toList(),
          workDir: spec.workDir,
        );
        final rp = resolved.plan;
        if (rp != null) {
          exec = rp.environment.isEmpty
              ? desktopExecLine(rp.executable, rp.arguments)
              : desktopExecLine('env', <String>[
                  for (final e in rp.environment.entries) '${e.key}=${e.value}',
                  rp.executable,
                  ...rp.arguments,
                ]);
        } else {
          exec = desktopExecLine(spec.file, spec.args);
        }
      } else {
        exec = desktopExecLine(spec.file, spec.args);
      }
      data = desktopShortcut(
        name: shortcutName(title),
        exec: exec,
        workDir: spec?.workDir ?? '',
      );
    } else if (spec == null) {
      data = urlShortcut(plan.url);
    } else {
      data = shellLink(target: spec.file, args: quoteArgs(spec.args), workDir: spec.workDir, idList: sys.idList?.call(spec.file));
    }
    sys.write(path, data);
  } on Object {
    return 'The shortcut could not be written.';
  }
  return 'Shortcut added: ${path.split(RegExp(r'[/\\]')).last}';
}

final RegExp _shortcutControlRx = RegExp(r'[\r\n\x00]');

String _stripShortcutControls(String s) => s.replaceAll(_shortcutControlRx, '');

/// The `Exec=` value that starts [file] with [args]: every argument in double quotes.
String desktopExecLine(String file, List<String> args) => <String>[_desktopExecArg(file), for (final a in args) _desktopExecArg(a)].join(' ');

/// One argument of an `Exec=` value (Desktop Entry Specification). The quoting rule wants a backslash before a backslash,
/// double quote, backtick and dollar sign inside the quotes and `%%` for a percent sign; the file's string escape
/// then doubles every backslash again, so one literal backslash is four in the file.
String _desktopExecArg(String arg) {
  final escaped = _stripShortcutControls(arg)
      .replaceAll(r'\', r'\\\\')
      .replaceAll('"', r'\\"')
      .replaceAll('`', r'\\`')
      .replaceAll(r'$', r'\\$')
      .replaceAll('%', '%%');
  return '"$escaped"';
}

/// A FreeDesktop `.desktop` entry for Linux desktops.
List<int> desktopShortcut({required String name, required String exec, String workDir = ''}) {
  final safeName = _stripShortcutControls(name);
  final safeExec = _stripShortcutControls(exec);
  final safeWorkDir = _stripShortcutControls(workDir);
  final sb = StringBuffer()
    ..writeln('[Desktop Entry]')
    ..writeln('Type=Application')
    ..writeln('Name=$safeName')
    ..writeln('Exec=$safeExec');
  if (safeWorkDir.isNotEmpty) {
    sb.writeln('Path=${safeWorkDir.replaceAll(r'\', r'\\')}');
  }
  sb.writeln('Terminal=false');
  return utf8.encode(sb.toString());
}

/// An internet shortcut (`.url`) with a link of a known scheme: ASCII, CRLF lines.
List<int> urlShortcut(String url) {
  final safeUrl = _stripShortcutControls(url);
  return <int>[...'[InternetShortcut]'.codeUnits, 13, 10, ...'URL=$safeUrl'.codeUnits, 13, 10];
}

/// UTF-16 text of a link's Unicode path (tests).
String linkUnicodePath(Uint8List link) {
  final d = ByteData.sublistView(link);
  final flags = d.getUint32(0x14, Endian.little);
  final infoAt = 0x4C + (flags & 0x01 != 0 ? 2 + d.getUint16(0x4C, Endian.little) : 0);
  final at = infoAt + d.getUint32(infoAt + 0x1C, Endian.little);
  final units = <int>[];
  for (var i = at; i + 1 < link.length; i += 2) {
    final c = d.getUint16(i, Endian.little);
    if (c == 0) break;
    units.add(c);
  }
  return String.fromCharCodes(units);
}

