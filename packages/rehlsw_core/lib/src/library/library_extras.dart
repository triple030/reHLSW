/// The licence page of a maker before a download (08-library G35) and the Quake shareware data for ezQuake (G36).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../common/bytes.dart' show hexOf;
import '../common/plain_failure.dart';
import '../common/sha256.dart';
import '../masters/lists.dart' show htmlDecode;
import 'library_download.dart';
import 'library_entry.dart';
import 'library_fs.dart';
import 'library_manifests.dart';
import 'library_releases.dart';

// Licence page (G35).

const int maxLicencePage = 2 * 1024 * 1024;
const int licenceTimeoutMs = 20000;
const String licenceAgree = 'I Agree', licenceDisagree = 'I Disagree';
const List<String> licenceReadHosts = ['github.com', 'www.moddb.com', 'ioquake3.org', 'www.ioquake3.org'];

/// The licence text of a page as lines for the window: an allowed host only, 2 MB read, tags and scripts removed, paragraphs by
/// numbered lines, headings in capitals and empty lines; [start] and [end] cut the text. Never throws: a page that cannot be read
/// gives lines that say so.
Future<List<String>> licenceLines(Downloader d, String url, {String start = '', String end = ''}) async {
  final host = httpsHost(url);
  if (host == null) return ['The license text could not be loaded (not an https page).', 'Open the license page to read it.'];
  if (!allowedDirect(url) && !licenceReadHosts.contains(host)) return ['The license is on the page of $host.', 'Open the license page to read it.'];
  try {
    final r = await d.open(url).timeout(const Duration(milliseconds: licenceTimeoutMs));
    if (r == null || r.status != 200) {
      r?.cancel?.call();
      throw DownloadRefused('HTTP ${r?.status ?? 0}');
    }
    final b = BytesBuilder(copy: false);
    await for (final c in r.body.timeout(const Duration(milliseconds: licenceTimeoutMs))) {
      final room = maxLicencePage - b.length;
      b.add(c.length > room ? c.sublist(0, room) : c);
      if (b.length >= maxLicencePage) {
        r.cancel?.call();
        break;
      }
    }
    return licenceTextLines(utf8.decode(b.takeBytes(), allowMalformed: true), start: start, end: end);
  } on Object catch (e) {
    return ['The license text could not be loaded (${e is DownloadRefused ? e.message : 'no answer'}).', 'Open the license page to read it.'];
  }
}

/// ASCII-only lowercasing preserving 1:1 code-unit indices (avoids Unicode expansion like U+0130).
String _asciiLower(String s) {
  final units = s.codeUnits;
  final out = List<int>.filled(units.length, 0);
  for (var i = 0; i < units.length; i++) {
    final c = units[i];
    out[i] = (c >= 0x41 && c <= 0x5A) ? c + 32 : c;
  }
  return String.fromCharCodes(out);
}

/// Linear-time HTML tag and block stripper (16 X5a: no backtracking regexes on up to 2 MB HTML).
String _stripHtmlLinear(String h) {
  final out = StringBuffer();
  final lower = _asciiLower(h);
  final len = h.length;
  var i = 0;
  while (i < len) {
    final lt = h.indexOf('<', i);
    if (lt < 0) {
      out.write(h.substring(i));
      break;
    }
    if (lt > i) out.write(h.substring(i, lt));
    if (lt + 3 < len && h.startsWith('<!--', lt)) {
      final end = h.indexOf('-->', lt + 4);
      if (end < 0) break;
      out.write(' ');
      i = end + 3;
      continue;
    }
    final gt = h.indexOf('>', lt + 1);
    if (gt < 0) break;
    final tag = lower.substring(lt + 1, gt).trim();
    String? skipClose;
    for (final blk in const ['script', 'style', 'svg', 'noscript']) {
      if (tag == blk || (tag.startsWith(blk) && tag.length > blk.length && (tag.codeUnitAt(blk.length) <= 0x20 || tag[blk.length] == '/'))) {
        skipClose = '</$blk>';
        break;
      }
    }
    if (skipClose != null) {
      final closeAt = lower.indexOf(skipClose, gt + 1);
      if (closeAt < 0) break;
      out.write(' ');
      i = closeAt + skipClose.length;
      continue;
    }
    if (tag == 'br' || tag == 'br/' || tag.startsWith('br ') || tag == '/p' || tag == '/div' || tag == '/li' || tag == '/pre' || tag == '/br' ||
        (tag.length == 3 && tag.startsWith('/h') && tag.codeUnitAt(2) >= 0x30 && tag.codeUnitAt(2) <= 0x39)) {
      out.write('\n');
    }
    i = gt + 1;
  }
  return out.toString();
}

/// The lines of a licence page's HTML (the parser part of [licenceLines]).
List<String> licenceTextLines(String html, {String start = '', String end = ''}) {
  final h = html.length > maxLicencePage ? html.substring(0, maxLicencePage) : html;
  var text = htmlDecode(_stripHtmlLinear(h));
  if (start.isNotEmpty) {
    final from = text.toLowerCase().indexOf(start.toLowerCase());
    if (from < 0) return ['The license text could not be loaded (license text not found).', 'Open the license page to read it.'];
    text = text.substring(from);
  }
  if (end.isNotEmpty) {
    final to = text.lastIndexOf(end);
    if (to > 200) text = text.substring(0, to);
  }
  final lines = <String>[];
  final cur = StringBuffer();
  void flush() {
    final one = cur.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    cur.clear();
    if (one.isEmpty || lines.length >= 400) return;
    if (lines.isNotEmpty) lines.add('');
    lines.add(one.length > 4000 ? one.substring(0, 4000) : one);
  }

  final caps = RegExp(r'^[A-Z][A-Z \-]{15,}$'), numbered = RegExp(r'^\d{1,2}\.\s{2,}\S');
  for (final raw in text.replaceAll('\r', '').split('\n').take(100000)) {
    final line = raw.trim();
    if (line.isEmpty || numbered.hasMatch(line) || caps.hasMatch(line)) flush();
    if (line.isNotEmpty) cur.write('$line ');
    if (caps.hasMatch(line)) flush();
  }
  flush();
  return lines;
}

// Quake shareware data (G36).

/// The shareware episode of Quake for the QuakeWorld clients: one file of the nQuake release, exact size and SHA-256 (the file never changes).
abstract final class QuakeShareware {
  static const String spec = 'github:nQuake/distfiles/qsw106.zip';
  static const String entry = 'ID1/PAK0.PAK';
  static const int pakSize = 18689235;
  static const String pakSha256 = '35a9c55e5e5a284a159ad2a62e0e8def23d829561fe2f54eb402dbc0a9a946af';
  static const int maxArchive = 40 * 1024 * 1024;

  static String pakPath(LibraryEntry g) => pjoin(pjoin(g.path, 'id1'), 'pak0.pak');

  /// QuakeWorld on Windows without pak0.pak and pak1.pak: offer it (after asking).
  static bool missing(LibFs fs, LibraryEntry g, {bool windows = true}) =>
      g.gameKey == 'quakeworld' && windows && !fs.exists(pakPath(g)) && !fs.exists(pjoin(pjoin(g.path, 'id1'), 'pak1.pak'));

  /// The client the question names (G36a): the entry's client name, else its title.
  static String clientOf(LibraryEntry g) => g.clientName.trim().isNotEmpty ? g.clientName.trim() : g.title.trim().isNotEmpty ? g.title.trim() : 'This client';

  /// The question before the download.
  static List<String> question(LibraryEntry g) => [
        '${clientOf(g)} needs the Quake data (id1/pak0.pak).',
        'The shareware episode (18 MB) can be loaded from the nQuake files.',
        'If you own Quake, copy pak0.pak and pak1.pak into:',
        pjoin(g.path, 'id1'),
      ];
  static const List<String> buttons = ['Download shareware data', 'Skip'];

  /// Loads the archive (its GitHub checksum), takes out the one file, checks its size and SHA-256, puts it at id1/pak0.pak.
  /// null = done, else the reason; nothing is left behind on a failure.
  static Future<String?> install(LibFs fs, LibraryEntry g, ReleaseResolver releases, Downloader d, ChunkInflaterFactory inflate,
      {void Function(String)? log, int expectSize = pakSize, String expectSha256 = pakSha256}) async {
    final say = log ?? (String _) {};
    final id1 = pjoin(g.path, 'id1');
    final zip = pjoin(id1, '.quake-data.zip');
    final part = pjoin(id1, '.quake-data.part');
    try {
      say('Source: official files of the nQuake project, $spec');
      final a = await releases.resolve(spec);
      if (a.sha256.isEmpty) return 'No checksum to check against.';
      if (a.size > maxArchive) return 'The file is bigger than expected.';
      await fetchToFile(d, a, fs, zip);
      final src = fs.openRead(zip);
      if (src == null) return 'The download is missing.';
      try {
        final dir = zipDirectoryOf(src, maxEntries: 1000);
        final e = dir?.where((x) => x.name == entry).firstOrNull;
        if (e == null) return 'The archive has no $entry.';
        if (e.size != expectSize) return 'The file in the archive has another size.';
        final w = fs.openWrite(part);
        final h = Sha256Hasher();
        var got = 0;
        bool out(Uint8List p) {
          got += p.length;
          if (got > expectSize) return false;
          h.add(p);
          w.add(p);
          return true;
        }

        var ok = true;
        try {
          if (e.method == 0) {
            final start = zipEntryStart(src, e);
            if (start == null) {
              ok = false;
            } else {
              for (var at = 0; at < e.size && ok; at += 1 << 20) {
                ok = out(src.read(start + at, e.size - at < 1 << 20 ? e.size - at : 1 << 20));
              }
            }
          } else if (e.method == 8) {
            final inf = inflate();
            final start = zipEntryStart(src, e);
            if (start == null) {
              ok = false;
            } else {
              for (var at = 0; at < e.packedSize && ok; at += 1 << 20) {
                ok = inf.add(src.read(start + at, e.packedSize - at < 1 << 20 ? e.packedSize - at : 1 << 20), out);
              }
              if (ok) ok = inf.finish(out);
            }
          } else {
            ok = false;
          }
        } finally {
          w.close();
        }
        if (!ok || got != expectSize) return 'The file in the archive is damaged.';
        if (hexOf(h.close()) != expectSha256) return 'The file in the archive is not the shareware pak0.pak.';
      } finally {
        src.close();
      }
      if (fs.exists(pakPath(g))) fs.delete(pakPath(g));
      fs.move(part, pakPath(g));
      say('Installed ${pakPath(g)}');
      return null;
    } on DownloadRefused catch (e) {
      return e.message;
    } on Object catch (e) {
      return plainFailure(e);
    } finally {
      fs.delete(zip);
      fs.delete(part);
    }
  }
}
