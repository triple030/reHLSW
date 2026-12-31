import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, FileStat, FileSystemEntity, FileSystemEntityType, FileSystemException, Link, Platform, Process;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ChangeNotifier, visibleForTesting;
import 'package:rehlsw_core/io.dart' show IoLibFs, deleteTreeAsync, ioChunkInflater, lanInflate, moveFileAsync, tryDeleteOwnedStageDirAsync, verifyFileSha256OffThread;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'archive_streams.dart';
import 'check_run.dart';
import 'desktop.dart' show isSafeHttpsUrl;
import 'game_data_copy.dart';
import 'games.dart' show entryName;
import 'install_row.dart';
import 'install_worker.dart';

export 'package:rehlsw_core/rehlsw_core.dart' show findProgram;
export 'install_row.dart';

final RegExp _ghPinnedDownloadRx = RegExp(
  r'^https://github\.com/([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})/releases/download/([A-Za-z0-9._\-+]{1,60})/[^/\s]+$',
);
final RegExp _ghLatestDownloadRx = RegExp(
  r'^https://github\.com/([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})/releases/latest/download/[^/\s]+$',
);

/// Derives a safe, browseable https release or provider page URL from an explicit [page],
/// a manifest/download [spec] (or raw https URL), or a fallback [host].
/// Returns null when no safe https URL can be derived.
String? resolveReleasePageUrl({String? page, String? spec, String? host}) {
  final explicit = page?.trim() ?? '';
  if (explicit.isNotEmpty && isSafeHttpsUrl(explicit)) {
    return explicit;
  }
  final s = spec?.trim() ?? '';
  if (s.isNotEmpty) {
    final gh = fetchSpecRx.firstMatch(s);
    if (gh != null) {
      final owner = gh.group(1)!;
      final repo = gh.group(2)!;
      final tag = gh.group(4);
      final url = tag != null && tag.isNotEmpty && !rollingTag(tag)
          ? 'https://github.com/$owner/$repo/releases/tag/$tag'
          : 'https://github.com/$owner/$repo/releases';
      return isSafeHttpsUrl(url) ? url : null;
    }
    final raw = directParts(s)?.$1 ?? (isSafeHttpsUrl(s) ? s : null);
    if (raw != null) {
      final ghPin = _ghPinnedDownloadRx.firstMatch(raw);
      if (ghPin != null) {
        final tag = ghPin.group(3)!;
        final url = !rollingTag(tag)
            ? 'https://github.com/${ghPin.group(1)}/${ghPin.group(2)}/releases/tag/$tag'
            : 'https://github.com/${ghPin.group(1)}/${ghPin.group(2)}/releases';
        return isSafeHttpsUrl(url) ? url : null;
      }
      final ghLatest = _ghLatestDownloadRx.firstMatch(raw);
      if (ghLatest != null) {
        final url = 'https://github.com/${ghLatest.group(1)}/${ghLatest.group(2)}/releases';
        return isSafeHttpsUrl(url) ? url : null;
      }
      final u = Uri.tryParse(raw);
      if (u != null && u.scheme == 'https' && u.host.isNotEmpty) {
        final h = u.host.toLowerCase();
        final segs = u.pathSegments.where((x) => x.isNotEmpty).toList();
        if (h == 'downloads.sourceforge.net' && segs.length >= 2 && segs[0] == 'project') {
          final url = 'https://sourceforge.net/projects/${segs[1]}/files/';
          if (isSafeHttpsUrl(url)) {
            return url;
          }
        }
        if (h == 'archive.org' && segs.length >= 2 && segs[0] == 'download') {
          final url = 'https://archive.org/details/${segs[1]}';
          if (isSafeHttpsUrl(url)) {
            return url;
          }
        }
        if (h == 'raw.githubusercontent.com' && segs.length >= 2) {
          final url = 'https://github.com/${segs[0]}/${segs[1]}';
          if (isSafeHttpsUrl(url)) {
            return url;
          }
        }
        final dir = segs.length > 1 ? '/${segs.sublist(0, segs.length - 1).join('/')}/' : '/';
        final url = 'https://$h$dir';
        if (isSafeHttpsUrl(url)) {
          return url;
        }
      }
    }
    final fallback = specPage(s);
    if (fallback != null && isSafeHttpsUrl(fallback)) {
      return fallback;
    }
  }
  final h = host?.trim().toLowerCase() ?? '';
  if (h.isNotEmpty && ownHostOk(h)) {
    final url = 'https://$h/';
    return isSafeHttpsUrl(url) ? url : null;
  }
  return null;
}

/// A heading as the manifest's style writes it (caps-colon by default; group headings never get a colon).
String headingText(String text, String style, {bool group = false}) {
  final s = headingStyles.contains(style) ? style : 'caps-colon';
  final caps = s.startsWith('caps') ? text.toUpperCase() : text;
  return !group && s.endsWith('colon') ? '$caps:' : caps;
}

/// The group heading of an extra: its own group, else "Add-ons".
String groupOf(ClientItem e) => e.group.isNotEmpty ? e.group : 'Add-ons';

/// A note line with its links (`[text](target)`): (text, target or null) parts.
List<(String, String?)> noteParts(String note) {
  final out = <(String, String?)>[];
  final rx = RegExp(r'\[([^\[\]]{1,80})\]\(([^()\s]{1,300})\)');
  var at = 0;
  for (final m in rx.allMatches(note.length > 400 ? note.substring(0, 400) : note)) {
    if (m.start > at) {
      out.add((note.substring(at, m.start), null));
    }
    out.add((m.group(1)!, m.group(2)));
    at = m.end;
  }
  if (at < note.length && at < 400) {
    out.add((note.substring(at, note.length > 400 ? 400 : note.length), null));
  }
  return out;
}

/// The official install of a game's free client (08 GD5, G24 to G36): the client choice, the extras, the release facts, the
/// sizes. Release lookups go through [resolve] (the meta cache in the program, a fake in tests).
class InstallPlan extends ChangeNotifier {
  InstallPlan(this.game, this.clients, {int client = 0, this.update, bool Function()? hasSevenZip})
      : client = client.clamp(0, clients.isEmpty ? 0 : clients.length - 1),
        _hasSevenZip = hasSevenZip ?? _probeHasSevenZip() {
    _resetTicks();
  }

  static bool Function() _probeHasSevenZip() {
    bool? found;
    return () => found ??= findSevenZipTool() != null;
  }

  final GameDef game;
  final List<ClientManifest> clients;
  int client;
  final bool Function() _hasSevenZip;

  /// True when [item] must be downloaded manually (explicitly manual, or a .7z archive when no system extractor is present).
  bool isItemManual(ClientItem item) =>
      item.manual || (!item.copy && item.keepAs.isEmpty && isSevenZipName(item.url.isNotEmpty ? item.url : item.spec) && !_hasSevenZip());

  /// An update (G40): the newer spec of the installed client.
  final ClientOffer? update;

  ClientManifest get manifest => clients[client];

  /// Extras of the chosen client; rows of one group stay together.
  List<ClientItem> get extras {
    final l = manifest.extras.toList();
    final order = <String>[];
    for (final e in l) {
      if (!order.contains(groupOf(e))) {
        order.add(groupOf(e));
      }
    }
    final idx = {for (var i = 0; i < l.length; i++) l[i]: i};
    l.sort((a, b) {
      final g = order.indexOf(groupOf(a)).compareTo(order.indexOf(groupOf(b)));
      return g != 0 ? g : idx[a]!.compareTo(idx[b]!);
    });
    return l;
  }

  final Set<int> ticked = <int>{};
  final Map<String, ReleaseAsset> assets = <String, ReleaseAsset>{};
  final Set<String> usedFallback = <String>{};
  final Map<String, String> failed = <String, String>{};
  final Map<String, int?> disk = <String, int?>{};
  final Set<String> _inFlight = <String>{};

  /// Whether the user opted to copy original commercial game files from an existing local folder.
  bool copyGameData = false;

  /// The source folder path entered or picked when [copyGameData] is true.
  String gameDataSource = '';
  Future<ReleaseAsset> Function(String spec)? _resolve;
  Future<int?> Function(ClientItem item, ReleaseAsset a)? _diskOf;
  bool Function(String spec)? _isCached;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _resetTicks() {
    ticked.clear();
    final x = extras;
    for (var i = 0; i < x.length; i++) {
      if (x[i].isDefault && !isItemManual(x[i]) && !x[i].noBox) {
        ticked.add(i);
      }
    }
  }

  /// The window title: "Install - " and the game without its engine tail (G6).
  String get title => 'Install - ${game.name.replaceFirst(versionTailRx, '')}';

  String get style => manifest.headingStyle.isNotEmpty ? manifest.headingStyle : game.headingStyle;

  /// The game's own folder (G31): the name in letters and digits.
  String get folder => Library.folderName(manifest.title.isNotEmpty ? manifest.title : game.name);

  void chooseClient(int i) {
    if (i == client || i < 0 || i >= clients.length) {
      return;
    }
    client = i;
    if (manifest.gameData == null) {
      copyGameData = false;
    }
    _resetTicks();
    _notify();
    final resolve = _resolve;
    if (resolve != null) {
      unawaited(lookUp(resolve, diskOf: _diskOf, isCached: _isCached, onlyMissing: true));
    }
  }

  void tick(int extra, bool on) {
    final x = extras;
    if (extra < 0 || extra >= x.length || isItemManual(x[extra]) || x[extra].noBox || failed.containsKey(x[extra].spec)) {
      return;
    }
    on ? ticked.add(extra) : ticked.remove(extra);
    _notify();
  }

  String _clientLine(int i) {
    final m = clients[i];
    if (m.steamApp > 0) {
      return 'Installs through Steam';
    }
    if (m.client != null && isItemManual(m.client!)) {
      if (!m.client!.manual) {
        final oldVer = outdatedSevenZipVersion();
        if (oldVer != null) {
          return 'Needs 7-Zip to unpack (.7z). Installed 7-Zip $oldVer is too old (requires 26.06 or newer). Update 7-Zip or download from the release page.';
        }
        return 'Needs 7-Zip to unpack (.7z). Install 7-Zip 26.06 or newer, or download from the release page.';
      }
      return m.info.isNotEmpty ? m.info : 'Manual client download from GitHub releases';
    }
    final f = failed[m.source];
    if (f != null) {
      return 'Release information not loaded: $f';
    }
    final a = assets[m.source];
    if (a == null) {
      return 'Looking up the newest release ...';
    }
    if (m.info.isNotEmpty) {
      return m.info;
    }
    return a.published.isNotEmpty ? '${a.release}, released ${a.published}' : (a.release.isNotEmpty ? a.release : a.name);
  }

  /// Short display label for a release or provider link (omits the leading `https://` scheme
/// so long release URLs fit cleanly at large text sizes while tooltips show the full URL).
String displayReleaseLink(String url) => url.startsWith('https://') ? url.substring(8) : url;

/// The rows of the OPTIONS list.
  List<InstallRow> rows() {
    final out = <InstallRow>[InstallRow('heading', headingText('Client', style, group: true))];
    for (var i = 0; i < clients.length; i++) {
      final m = clients[i];
      final a = assets[m.source];
      final page = resolveReleasePageUrl(
        page: m.client?.page ?? (m.steamApp > 0 ? m.storePage : null),
        spec: m.source,
      );
      final isManualClient = m.client != null && isItemManual(m.client!);
      final isRollingClient = m.client != null && m.client!.rolling;
      final clientSize = m.steamApp > 0
          ? 'Steam'
          : isManualClient
              ? 'manual'
              : (a != null
                  ? formatSize(a.size)
                  : (i == client || _inFlight.contains(m.source)
                      ? '...'
                      : (isRollingClient ? 'rolling' : '')));
      out.add(InstallRow('client', m.name, index: i, checked: i == client, size: clientSize, page: page));
      // the chosen client says its release, its about line, and its clickable source link
      if (i == client) {
        out.add(InstallRow('note', _clientLine(i), index: i));
        // 08 G61: an own client file's host is said before the download
        if (m.source.startsWith('own:')) {
          out.add(InstallRow('note', 'Downloads from ${specHost(m.source)}', index: i));
        }
        for (final l in wrapNote(m.about)) {
          out.add(InstallRow('note', l, index: i));
        }
        if (page != null && page.isNotEmpty) {
          out.add(InstallRow('link', displayReleaseLink(page), index: i, page: page));
        }
      }
    }
    final x = extras;
    var group = '';
    for (var i = 0; i < x.length; i++) {
      final e = x[i];
      if (groupOf(e) != group) {
        group = groupOf(e);
        out.add(InstallRow('heading', headingText(group, style, group: true)));
      }
      if (isItemManual(e)) {
        out.add(InstallRow('web', e.name, index: i, size: 'web page', page: resolveReleasePageUrl(page: e.page, spec: e.spec)));
        continue;
      }
      final a = assets[e.spec];
      final dead = failed.containsKey(e.spec);
      final extraPage = resolveReleasePageUrl(page: e.page, spec: e.spec);
      out.add(
        InstallRow(
          'extra',
          e.name,
          index: i,
          checked: ticked.contains(i) && !dead,
          enabled: !dead && !e.noBox,
          size: dead ? 'not available' : (a == null ? '...' : formatSize(a.size)),
          page: extraPage,
        ),
      );
      if (extraPage != null && extraPage.isNotEmpty) {
        out.add(InstallRow('link', displayReleaseLink(extraPage), index: i, page: extraPage, forExtra: true));
      }
    }
    return out;
  }

  /// What is downloaded: the client and the ticked extras.
  List<ClientItem> get chosen => [
    if (manifest.client != null && !isItemManual(manifest.client!)) manifest.client!,
    for (final (i, e) in extras.indexed)
      if (ticked.contains(i) && !isItemManual(e) && !failed.containsKey(e.spec)) e,
  ];

  /// "Download: SIZE" once every chosen size is known (G29 facts, sizes from the core).
  String downloadLine() {
    var sum = 0;
    for (final e in chosen) {
      final a = assets[e.spec];
      if (a == null) {
        return 'Download: reading the sizes from the releases ...';
      }
      sum += a.size;
    }
    return 'Download: ${formatSize(sum)}';
  }

  String diskLine() {
    var sum = 0;
    var pending = false;
    for (final e in chosen) {
      if (!disk.containsKey(e.spec)) {
        pending = true;
        continue;
      }
      final d = disk[e.spec];
      if (d == null) {
        return '';
      }
      sum += d;
    }
    return pending ? 'On disk: reading the sizes ...' : 'On disk: ${formatSize(sum)}';
  }

  static const String _rollingDigestNote = 'Rolling GitHub builds verified by GitHub Releases API SHA-256 digest';

  /// The notes under the list (links kept as parts), with a dynamic rolling SHA-256 note when any chosen build is rolling.
  List<String> get notes {
    final base = manifest.notes;
    final hasRolling = (manifest.client?.rolling ?? false) || chosen.any((i) => i.rolling);
    if (!hasRolling || base.contains(_rollingDigestNote)) {
      return base;
    }
    return <String>[...base, _rollingDigestNote];
  }

  /// Looks up the selected client, its extras, and any zero-API or cached unselected clients.
  /// Uncached rolling lookups for unselected clients are deferred until selected via [chooseClient].
  Future<void> lookUp(
    Future<ReleaseAsset> Function(String spec) resolve, {
    Future<int?> Function(ClientItem item, ReleaseAsset a)? diskOf,
    bool Function(String spec)? isCached,
    bool onlyMissing = false,
  }) async {
    _resolve = resolve;
    _diskOf = diskOf;
    _isCached = isCached;
    final wanted = <(String, ClientItem?)>[
      if (manifest.steamApp == 0 && manifest.source.isNotEmpty && (manifest.client == null || !isItemManual(manifest.client!)))
        (manifest.source, manifest.client),
      for (final e in manifest.extras)
        if (!isItemManual(e)) (e.spec, e),
      for (final m in clients)
        if (!identical(m, manifest) &&
            m.steamApp == 0 &&
            m.source.isNotEmpty &&
            (m.client == null || !isItemManual(m.client!)) &&
            (isDirectPinnedSpec(m.source) || (isCached?.call(m.source) ?? false)))
          (m.source, m.client),
    ];
    final seen = <String>{};
    final queue = <(String, ClientItem?)>[];
    for (final entry in wanted) {
      final (spec, item) = entry;
      if (!seen.add(spec) || _inFlight.contains(spec)) {
        continue;
      }
      if (onlyMissing) {
        if (failed.containsKey(spec)) {
          continue;
        }
        final needsDisk = item != null && (!item.required || manifest.source == spec) && !disk.containsKey(spec);
        if (assets.containsKey(spec) && !needsDisk) {
          continue;
        }
      }
      _inFlight.add(spec);
      queue.add(entry);
    }
    if (queue.isEmpty) {
      return;
    }
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (_disposed) {
          queue.clear();
          break;
        }
        final (spec, item) = queue.removeAt(0);
        try {
          final ReleaseAsset a;
          if (onlyMissing && assets.containsKey(spec)) {
            a = assets[spec]!;
          } else if (item != null && item.hasFallback) {
            final resolved = await resolveItemWithFallback(item, resolve);
            a = resolved.asset;
            if (resolved.usedFallback) {
              usedFallback.add(spec);
            } else {
              usedFallback.remove(spec);
            }
          } else {
            a = await resolve(spec);
            usedFallback.remove(spec);
          }
          assets[spec] = a;
          failed.remove(spec);
          if (item != null && !item.required) {
            if (!onlyMissing || !disk.containsKey(spec)) {
              disk[spec] = item.copy ? a.size : await diskOf?.call(item, a);
            }
          } else if (item != null && item.required && manifest.source == spec) {
            if (!onlyMissing || !disk.containsKey(spec)) {
              disk[spec] = await diskOf?.call(item, a);
            }
          }
        } on Object catch (e) {
          logFailure('Download of $spec', e);
          failed[spec] = plainReason(e);
          disk[spec] = 0;
          final x = extras;
          for (var i = 0; i < x.length; i++) {
            if (x[i].spec == spec) {
              ticked.remove(i);
            }
          }
        } finally {
          _inFlight.remove(spec);
        }
        _notify();
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
  }
}

/// A dim note cut into lines of at most [max] characters at blanks (the options list is 357 px wide).
List<String> wrapNote(String s, {int max = 72}) {
  final out = <String>[];
  var cur = '';
  for (final w in s.split(' ').where((x) => x.isNotEmpty).take(60)) {
    if (cur.isNotEmpty && cur.length + 1 + w.length > max) {
      out.add(cur);
      cur = w;
    } else {
      cur = cur.isEmpty ? w : '$cur $w';
    }
  }
  if (cur.isNotEmpty) {
    out.add(cur);
  }
  return out.take(3).toList();
}

/// One line of an install or uninstall log (08 GD8): errors in danger, one line each.
typedef LogLine = ({String text, bool error});

/// Formats a transfer rate in plain units (B/s, KB/s, MB/s, GB/s).
String formatTransferRate(double bytesPerSecond) {
  if (!bytesPerSecond.isFinite || bytesPerSecond <= 0) {
    return '0 B/s';
  }
  const int kb = 1024;
  const int mb = 1 << 20;
  const int gb = 1 << 30;
  if (bytesPerSecond >= gb) {
    return '${(bytesPerSecond / gb).toStringAsFixed(1)} GB/s';
  }
  if (bytesPerSecond >= mb) {
    return '${(bytesPerSecond / mb).toStringAsFixed(1)} MB/s';
  }
  if (bytesPerSecond >= kb) {
    return '${(bytesPerSecond / kb).toStringAsFixed(0)} KB/s';
  }
  return '${bytesPerSecond.round()} B/s';
}

/// Formats received bytes (with optional total size and transfer rate) in plain B, KB, MB, or GB units.
String formatDownloadProgress(int received, int total, {double? bytesPerSecond}) {
  final got = received < 0 ? 0 : received;
  final sum = total < 0 ? 0 : total;
  const int kb = 1024;
  const int mb = 1 << 20;
  const int gb = 1 << 30;
  final String bytes;
  if (sum > 0) {
    if (sum >= gb) {
      bytes = '${(got / gb).toStringAsFixed(2)} / ${(sum / gb).toStringAsFixed(2)} GB';
    } else if (sum >= mb) {
      bytes = '${(got / mb).toStringAsFixed(1)} / ${(sum / mb).toStringAsFixed(1)} MB';
    } else if (sum >= kb) {
      bytes = '${(got / kb).toStringAsFixed(0)} / ${(sum / kb).toStringAsFixed(0)} KB';
    } else {
      bytes = '$got / $sum B';
    }
  } else {
    if (got >= gb) {
      bytes = '${(got / gb).toStringAsFixed(2)} GB';
    } else if (got >= mb) {
      bytes = '${(got / mb).toStringAsFixed(1)} MB';
    } else if (got >= kb) {
      bytes = '${(got / kb).toStringAsFixed(0)} KB';
    } else {
      bytes = '$got B';
    }
  }
  if (bytesPerSecond != null && bytesPerSecond.isFinite && bytesPerSecond > 0) {
    return '$bytes (${formatTransferRate(bytesPerSecond)})';
  }
  return bytes;
}

/// Tracks smoothed live download throughput over a rolling window and throttles UI updates.
class TransferMeter {
  TransferMeter({
    int Function()? nowMs,
    this.updateIntervalMs = 200,
    this.minRateElapsedMs = 250,
    this.windowMs = 2000,
  }) : _nowMs = nowMs ?? _stopwatchClock();

  final int Function() _nowMs;
  final int updateIntervalMs;
  final int minRateElapsedMs;
  final int windowMs;

  int? _startMs;
  int _lastEmitMs = -1;
  final List<(int, int)> _samples = <(int, int)>[];

  static int Function() _stopwatchClock() {
    final sw = Stopwatch()..start();
    return () => sw.elapsedMilliseconds;
  }

  /// Records [got] total bytes received so far (out of [total], or 0 when unknown).
  /// Returns the formatted transfer progress and smoothed rate when an update is due,
  /// or null when throttled. Emits immediately on the first chunk and when [got] reaches [total].
  ({String detail, double? bytesPerSecond})? record(int got, {int total = 0}) {
    final bytes = got < 0 ? 0 : got;
    final now = _nowMs();
    final start = _startMs;
    if (start == null) {
      _startMs = now;
      _samples.add((0, bytes));
      _lastEmitMs = 0;
      return (detail: formatDownloadProgress(bytes, total), bytesPerSecond: null);
    }
    final elapsed = now >= start ? now - start : 0;
    final isLast = total > 0 && bytes >= total;
    if (!isLast && elapsed - _lastEmitMs < updateIntervalMs) {
      return null;
    }
    if (elapsed > _samples.last.$1) {
      _samples.add((elapsed, bytes));
      while (_samples.length > 2 && elapsed - _samples[1].$1 >= windowMs) {
        _samples.removeAt(0);
      }
    }
    double? rate;
    if (elapsed >= minRateElapsedMs) {
      final (t0, b0) = _samples.first;
      final dt = elapsed - t0;
      final db = bytes - b0;
      if (dt > 0 && db > 0) {
        rate = db * 1000.0 / dt;
      }
    }
    _lastEmitMs = elapsed;
    return (detail: formatDownloadProgress(bytes, total, bytesPerSecond: rate), bytesPerSecond: rate);
  }
}

/// The state of a running job (install, uninstall, move) for its progress window.
class JobState extends ChangeNotifier {
  String status = 'Preparing...';
  String detail = '';
  double fraction = 0;
  final List<LogLine> log = <LogLine>[];
  bool done = false;

  /// The reason when it stopped (GD10 Install log).
  String? problem;
  bool _cancel = false;
  final Completer<void> _cancelled = Completer<void>();
  bool get cancelled => _cancel;
  Future<void> get onCancel => _cancelled.future;

  /// Where the content comes from (GD8 hosting box).
  String host = '';

  /// Destination release or provider page opened when clicking the hosting box.
  String hostUrl = '';

  /// The word before [host]: an own client file's download is no official release (08 G61).
  String hostLabel = 'OFFICIAL RELEASE';

  void say(String s, {bool error = false}) {
    if (log.length < 2000) {
      log.add((text: s.length > 400 ? s.substring(0, 400) : s, error: error));
    }
    notifyListeners();
  }

  void step(String s, double f, {String detail = ''}) {
    status = s;
    this.detail = detail;
    fraction = f.clamp(0, 1);
    notifyListeners();
  }

  void finish({String? problem, String text = 'Installed.'}) {
    done = true;
    detail = '';
    this.problem = problem;
    if (problem == null) {
      status = text;
      fraction = 1;
    }
    notifyListeners();
  }

  void cancel() {
    _cancel = true;
    if (!_cancelled.isCompleted) {
      _cancelled.complete();
    }
    notifyListeners();
  }

  /// The log as text (Copy to clipboard: the full lines).
  String get text => [for (final l in log) l.text].join('\r\n');
}

/// Default caps for the verified shared extra cache (`cache/extras`).
const int defaultExtraCacheMaxBytes = 1024 * 1024 * 1024;
const int defaultExtraCacheMaxItemBytes = 512 * 1024 * 1024;

/// What an install needs from the program (fakes in tests).
class InstallEnv {
  InstallEnv({
    required this.fs,
    required this.library,
    required this.downloader,
    required this.resolve,
    this.invalidateRelease,
    required this.downloadDir,
    required this.inflate,
    required this.newId,
    this.extraCacheDir,
    this.extraCacheMaxBytes = defaultExtraCacheMaxBytes,
    this.extraCacheMaxItemBytes = defaultExtraCacheMaxItemBytes,
    this.stream,
    this.tarDecoders,
    this.eula,
    this.trust,
    this.runnable,
    this.runnableBatch,
    this.idle = downloadIdle,
    this.paint,
    this.clockMs,
  });

  final LibFs fs;
  final Library library;
  final Downloader downloader;
  final Future<ReleaseAsset> Function(String spec) resolve;
  final void Function(String spec)? invalidateRelease;
  final String downloadDir;

  /// Optional folder for verified shared extra archives; defaults to `<library>/cache/extras` when null.
  final String? extraCacheDir;
  final int extraCacheMaxBytes;
  final int extraCacheMaxItemBytes;
  final BoundedInflate inflate;
  final ChunkInflaterFactory? stream;
  final Map<TarCompression, ChunkInflaterFactory>? tarDecoders;
  final String Function() newId;

  /// The licence question (G35): true = I Agree.
  final Future<bool> Function(ClientItem item)? eula;

  /// Holds an official installer without write or delete sharing and reads its signer (G43).
  final InstallerTrust? trust;

  /// Sets the execute bit of the installed program (Linux: a zip or a copied AppImage has none); null on Windows.
  final FutureOr<void> Function(String file)? runnable;

  /// Sets the execute bit of installed programs in one async batch (Linux); takes precedence over [runnable] when set.
  final Future<void> Function(List<String> files)? runnableBatch;

  /// How long a download may get no data (G29b).
  final Duration idle;

  /// Waits until the window has drawn the last status (GD8d: before an unpack holds the isolate); null in plain tests.
  final Future<void> Function()? paint;

  /// Optional monotonic millisecond clock for deterministic download rate tests.
  final int Function()? clockMs;
}

/// The running jobs of a library by game and by folder (08 GD8e): one install per game, one job per folder, in every window.
abstract final class RunningJobs {
  static final Expando<Set<String>> _held = Expando<Set<String>>('jobs');

  static Set<String> _of(Library lib) => _held[lib] ??= <String>{};

  static String game(String key) => 'game:${key.toLowerCase()}';
  static String folder(String path) => 'dir:${_collapse(pnorm(path))}';

  /// The path without `.` and `..` parts: a spelling with dots holds the same folder as the plain one.
  static String _collapse(String p) {
    final parts = <String>[];
    for (final seg in p.split('/')) {
      if (seg == '.' || (seg.isEmpty && parts.isNotEmpty)) {
        continue;
      }
      if (seg == '..') {
        if (parts.isNotEmpty && parts.last.isNotEmpty && !parts.last.endsWith(':')) {
          parts.removeLast();
        }
        continue;
      }
      parts.add(seg);
    }
    return parts.join('/');
  }

  static bool busy(Library lib, String id) => _of(lib).contains(id);

  /// Takes every one of [ids], or none when one is held; false = held. A folder is held by a job on it, on a folder
  /// inside it or on a folder around it (a mod job into an install against Uninstall or Update of that install).
  static bool take(Library lib, List<String> ids) {
    final held = _of(lib);
    if (ids.any((id) => held.any((h) => _clash(h, id)))) {
      return false;
    }
    held.addAll(ids);
    return true;
  }

  static bool _clash(String a, String b) =>
      a == b || (a.startsWith('dir:') && b.startsWith('dir:') && (a.startsWith('$b/') || b.startsWith('$a/')));

  static void release(Library lib, List<String> ids) => _of(lib).removeAll(ids);
}

/// A failure as one plain line (GD8f): a file error with its path and the system's reason, never the exception text.
String plainReason(Object e) {
  if (e is DownloadRefused) {
    return e.message;
  }
  if (e is FileSystemException) {
    final why = (e.osError?.message ?? e.message).trim();
    final op = e.message.toLowerCase();
    final verb = op.contains('read') || op.contains('open') ? 'read' : (op.contains('delet') ? 'delete' : 'write');
    return e.path == null || e.path!.isEmpty ? why : 'Could not $verb ${e.path}: $why';
  }
  return plainFailure(e);
}

/// Default install folder for [plan] under [installRoot]: uses `plan.folder` unless a library entry for a different
/// client or a different game already occupies that folder, in which case it picks a distinct folder named after the
/// client (adding a numeric suffix only if needed).
String defaultInstallTarget(Library lib, String installRoot, InstallPlan plan) {
  final m = plan.manifest;
  final wantGame = plan.game.key;
  final wantClient = m.name.trim().toLowerCase();

  bool conflicts(String path) {
    final norm = pnorm(path).toLowerCase();
    for (final e in lib.entries) {
      if (pnorm(e.path).toLowerCase() != norm) {
        continue;
      }
      if (e.gameKey != wantGame) {
        return true;
      }
      final existingClient = e.clientName.trim().toLowerCase();
      if (existingClient.isNotEmpty && wantClient.isNotEmpty && existingClient != wantClient) {
        return true;
      }
    }
    return false;
  }

  final base = pjoin(installRoot, plan.folder);
  if (!conflicts(base)) {
    return base;
  }
  final clientFolder = Library.folderName(m.name);
  final altBase = clientFolder.isNotEmpty && clientFolder.toLowerCase() != plan.folder.toLowerCase() ? clientFolder : plan.folder;
  final firstAlt = pjoin(installRoot, altBase);
  if (!conflicts(firstAlt) && (!lib.fs.dirExists(firstAlt) || lib.fs.files(firstAlt).isEmpty && lib.fs.dirs(firstAlt).isEmpty)) {
    return firstAlt;
  }
  for (var i = 2; i < 100; i++) {
    final cand = pjoin(installRoot, '$altBase$i');
    if (!conflicts(cand) && !lib.fs.dirExists(cand)) {
      return cand;
    }
  }
  return firstAlt;
}

/// Installs the chosen client and extras into [target] (G29 to G34, G40): the entry is incomplete until every file is in
/// (G8), files are staged (all in or none), the marker names the game (G4); an update installs over the folder.
Future<LibraryEntry?> runInstall(
  InstallPlan plan,
  String target,
  InstallEnv env,
  JobState job, {
  LibraryEntry? existing,
  String? gameDataSource,
}) async {
  if (plan.manifest.client == null) {
    job.finish(problem: 'The manifest names no client.');
    return null;
  }
  final jobs = [RunningJobs.game(plan.game.key), RunningJobs.folder(target)];
  if (!RunningJobs.take(env.library, jobs)) {
    job.finish(problem: '${plan.game.name.replaceFirst(versionTailRx, '')} is being installed already. Wait until it is done.');
    return null;
  }
  if (DebugLog.enabled) {
    DebugLog.log('install', 'start game=${plan.game.key} client=${DebugLog.safeVal('client', plan.manifest.name, maxLen: 48)}');
  }
  try {
    final res = await _install(plan, target, env, job, existing, gameDataSource: gameDataSource);
    if (DebugLog.enabled) {
      final err = job.problem;
      DebugLog.log(
        'install',
        'done game=${plan.game.key} ok=${res != null && err == null}${err != null ? ' err=${DebugLog.safeVal('err', err, maxLen: 64)}' : ''}',
      );
    }
    return res;
  } finally {
    RunningJobs.release(env.library, jobs);
  }
}

Future<LibraryEntry?> _install(
  InstallPlan plan,
  String target,
  InstallEnv env,
  JobState job,
  LibraryEntry? existing, {
  String? gameDataSource,
}) async {
  final fs = env.fs;
  final m = plan.manifest;
  final root = pdir(target), dir = pname(target);
  final same = existing != null && pnorm(existing.path) == pnorm(target);
  final bad = same ? null : checkInstallTarget(fs, root, dir, allowExisting: m.openFolder);
  if (bad != null) {
    job.finish(problem: bad);
    return null;
  }
  final dataSpec = m.gameData;
  final copySource = (gameDataSource ?? (plan.copyGameData ? plan.gameDataSource : '')).trim();
  final shouldCopyData = dataSpec != null && copySource.isNotEmpty;
  if (shouldCopyData) {
    final dataCheck = validateGameDataSource(fs, dataSpec, copySource, target: target);
    if (!dataCheck.valid) {
      job.finish(problem: dataCheck.error);
      return null;
    }
  }
  final spec = plan.update?.spec ?? m.source;
  job.host = spec.isNotEmpty ? specHost(spec) : (httpsHost(m.client?.page ?? '') ?? 'github.com');
  job.hostUrl = resolveReleasePageUrl(page: m.client?.page, spec: spec, host: job.host) ?? '';
  if (spec.startsWith('own:')) {
    job.hostLabel = 'DOWNLOAD FROM';
  }
  final items = [for (final e in plan.chosen) e.required && plan.update != null ? _withSpec(e, spec) : e];
  if (items.isEmpty && !shouldCopyData) {
    job.finish(problem: 'Select at least one component to install.');
    return null;
  }
  final downloadScale = items.isEmpty ? 0.0 : (shouldCopyData ? 0.85 : 1.0);
  var committed = false;
  StagedFiles? staged;
  var hadFiles = false;
  var keptInstalled = false;
  ReleaseAsset? clientAsset;
  // GD8b: the log names the source before anything is fetched
  job
    ..say(spec.startsWith('own:') ? 'Source: own download' : 'Source: official release')
    ..say(spec.isNotEmpty ? '  $spec' : '  ${m.client?.page ?? m.name}');
  try {
    // The marker makes a folder reHLSW's own (G3: Uninstall deletes it). A folder that had files before (open-folder) never gets it.
    hadFiles = fs.dirExists(target) && !fs.exists(pjoin(target, gameMarker)) && (fs.files(target).isNotEmpty || fs.dirs(target).isNotEmpty);
    if (hadFiles) {
      job.say('The folder had files already: Uninstall will not delete it.');
    }
    // Sweep stale reHLSW-owned stage siblings for this target left by an earlier interrupted install.
    // RunningJobs already holds this target folder so no other install on this target can be active.
    if (root.isNotEmpty && dir.isNotEmpty && fs.dirExists(root)) {
      final stagePrefix = '${dir.toLowerCase()}.rehlsw-stage-';
      for (final d in fs.dirs(root)) {
        if (!isSafeChildName(d)) {
          continue;
        }
        if (d.toLowerCase().startsWith(stagePrefix)) {
          final sibling = pjoin(root, d);
          if (isMarkedStageDir(fs, sibling)) {
            await tryDeleteOwnedStageDirAsync(fs, sibling);
          }
        }
      }
    }
    var stageDir = '$target.part';
    if (!isOwnedStageDir(fs, stageDir)) {
      stageDir = '$target.rehlsw-stage-${env.newId()}';
    } else if (fs.dirExists(stageDir)) {
      if (!await tryDeleteOwnedStageDirAsync(fs, stageDir)) {
        stageDir = '$target.rehlsw-stage-${env.newId()}';
      }
    }
    if (isMarkedStageDir(fs, '$target.part.7z')) {
      await tryDeleteOwnedStageDirAsync(fs, '$target.part.7z');
    }
    staged = StagedFiles(fs, target, stageDir: stageDir);
    final assets = <ClientItem, ReleaseAsset>{};
    final itemUsedFallback = <ClientItem>{};
    final motwUrlByRel = <String, String>{};
    for (final it in items) {
      if (job.cancelled) {
        throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
      }
      if (it.installer) {
        throw DownloadRefused('${it.name}: game installers are not supported. Download from the project page instead.');
      }
      if (it.eula != null && env.eula != null && !await env.eula!(it)) {
        throw DownloadRefused('${it.name}: the license was not accepted.');
      }
      try {
        final cachedAsset = plan.assets[it.spec];
        final ResolvedItemAsset resolved;
        if (cachedAsset != null) {
          final fromFb = plan.usedFallback.contains(it.spec);
          resolved = ResolvedItemAsset(
            cachedAsset,
            spec: fromFb ? it.fallbackSpec : it.spec,
            usedFallback: fromFb,
          );
        } else {
          resolved = await resolveItemWithFallback(
            it,
            env.resolve,
            isCancelled: () => job.cancelled,
            onFallback: (why) => job.say('${it.name}: primary source unavailable ($why), trying fallback ...'),
          );
        }
        final a = resolved.asset;
        // unsupported archives (rar, tar.zst, or .7z without system tool) are refused before download
        if (!it.copy && it.keepAs.isEmpty) {
          if (isSevenZipName(a.name)) {
            if (findSevenZipTool() == null) {
              throw DownloadRefused(_sevenZipRequiredMessage(a.name));
            }
          } else if (!unpackable(a.name)) {
            throw DownloadRefused('${a.name}: this archive format cannot be unpacked. Nothing was downloaded.');
          }
        }
        assets[it] = a;
        if (resolved.usedFallback) {
          itemUsedFallback.add(it);
        }
      } on Object catch (e) {
        if (it.required) {
          rethrow;
        }
        job
          ..say('${it.name}: ${plainReason(e)}', error: true)
          ..say('  (skipping)', error: true);
      }
    }
    final total = assets.values.fold<int>(0, (n, a) => n + a.size);
    final cacheDir = _extraCacheDirOf(env);
    var before = 0;
    for (final it in items) {
      final initialAsset = assets[it];
      if (initialAsset == null) {
        continue;
      }
      var a = initialAsset;
      if (it.required) {
        clientAsset = a;
      }
      var cacheName = cacheDir.isNotEmpty ? _extraCacheName(it, a, maxItemBytes: env.extraCacheMaxItemBytes) : null;
      var cachePath = cacheName == null ? null : pjoin(cacheDir, cacheName);
      var file = pjoin(env.downloadDir, '${plan.game.key}-${a.name}');
      var fromCache = false;
      var savedToCache = false;
      String? check;
      if (cachePath != null && fs.exists(cachePath)) {
        if (job.cancelled) {
          throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
        }
        if (await _verifyFileSha256Async(fs, cachePath, a.sha256.toLowerCase(), expectedSize: a.size, cancel: job.onCancel)) {
          fromCache = true;
          file = cachePath;
          final cachedSize = fs.size(cachePath) ?? a.size;
          before += a.size;
          job
            ..say('Using cached ${it.name} (${formatSize(cachedSize)})')
            ..step('Using cached ${it.name} ...', total == 0 ? 0 : (before / total) * downloadScale);
          _touchExtraCacheOrder(fs, cacheDir, cacheName!);
        } else {
          try {
            fs.delete(cachePath);
          } on Object {
            // best-effort removal of corrupt cached archive
          }
        }
      }
      if (!fromCache) {
        Future<String> downloadAsset(ReleaseAsset targetAsset, String targetFile) {
          final label = 'Downloading ${it.name} ...';
          job
            ..say('Downloading ${it.name} (${formatSize(targetAsset.size)}) from ${Uri.tryParse(targetAsset.url)?.host ?? targetAsset.url}')
            ..step(label, total == 0 ? 0 : (before / total) * downloadScale);
          final meter = TransferMeter(nowMs: env.clockMs);
          return fetchToFile(
            env.downloader,
            targetAsset,
            fs,
            targetFile,
            cancel: job.onCancel,
            idle: env.idle,
            progress: (got) {
              if (job.cancelled) {
                throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
              }
              final sample = meter.record(got, total: targetAsset.size);
              if (sample != null) {
                job.step(label, total == 0 ? 0 : ((before + got) / total) * downloadScale, detail: sample.detail);
              }
            },
          );
        }

        try {
          check = await downloadAsset(a, file);
        } on Object catch (e) {
          final rollingSpec = !itemUsedFallback.contains(it) && (it.rolling || isRollingGithubSpec(it.spec));
          if (!job.cancelled && rollingSpec && e is DownloadRefused && e.kind == DownloadFailureKind.checksumMismatch) {
            if (DebugLog.enabled) {
              DebugLog.log('install', 'rolling_retry spec=${DebugLog.safeVal('spec', it.spec, maxLen: 80)}');
            }
            job.say('${it.name}: rolling build changed, checking the newest release ...');
            env.invalidateRelease?.call(it.spec);
            plan.assets.remove(it.spec);
            final freshAsset = await env.resolve(it.spec);
            if (job.cancelled) {
              throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
            }
            if (freshAsset.sha256.toLowerCase() == a.sha256.toLowerCase()) {
              rethrow;
            }
            if (!it.copy && it.keepAs.isEmpty) {
              if (isSevenZipName(freshAsset.name)) {
                if (findSevenZipTool() == null) {
                  throw DownloadRefused(_sevenZipRequiredMessage(freshAsset.name));
                }
              } else if (!unpackable(freshAsset.name)) {
                throw DownloadRefused('${freshAsset.name}: this archive format cannot be unpacked. Nothing was downloaded.');
              }
            }
            a = freshAsset;
            assets[it] = freshAsset;
            plan.assets[it.spec] = freshAsset;
            if (it.required) {
              clientAsset = freshAsset;
            }
            file = pjoin(env.downloadDir, '${plan.game.key}-${freshAsset.name}');
            cacheName = cacheDir.isNotEmpty ? _extraCacheName(it, freshAsset, maxItemBytes: env.extraCacheMaxItemBytes) : null;
            cachePath = cacheName == null ? null : pjoin(cacheDir, cacheName);
            check = await downloadAsset(freshAsset, file);
          } else {
            if (job.cancelled || itemUsedFallback.contains(it) || !it.hasFallback || !isRemoteUnavailableError(e)) {
              rethrow;
            }
            job.say('${it.name}: primary download unavailable (${plainReason(e)}), trying fallback ...');
            final fbAsset = await env.resolve(it.fallbackSpec);
            if (job.cancelled) {
              throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
            }
            if (!it.copy && it.keepAs.isEmpty) {
              if (isSevenZipName(fbAsset.name)) {
                if (findSevenZipTool() == null) {
                  throw DownloadRefused(_sevenZipRequiredMessage(fbAsset.name));
                }
              } else if (!unpackable(fbAsset.name)) {
                throw DownloadRefused('${fbAsset.name}: this archive format cannot be unpacked. Nothing was downloaded.');
              }
            }
            itemUsedFallback.add(it);
            a = fbAsset;
            assets[it] = fbAsset;
            if (it.required) {
              clientAsset = fbAsset;
            }
            file = pjoin(env.downloadDir, '${plan.game.key}-${fbAsset.name}');
            cacheName = cacheDir.isNotEmpty ? _extraCacheName(it, fbAsset, maxItemBytes: env.extraCacheMaxItemBytes) : null;
            cachePath = cacheName == null ? null : pjoin(cacheDir, cacheName);
            check = await downloadAsset(fbAsset, file);
          }
        }
        fs.markDownloaded(file, hostUrl: a.url);
        before += a.size;
      }
      try {
        if (!fromCache && check != null) {
          job.say('$check checked: ok');
        }
        final useWorker = _canUseWorker(env);
        final progressFrac = total == 0 ? 0.0 : (before / total) * downloadScale;
        final stagedBefore = staged.files.toSet();
        if (it.copy || it.keepAs.isNotEmpty) {
          final fileName = it.keepAs.isNotEmpty ? it.keepAs : a.name;
          final keepRel = '${it.into}$fileName';
          if (useWorker) {
            final res = await unpackItemInWorker(
              kind: 'copy',
              target: target,
              archivePath: file,
              archiveName: a.name,
              item: it,
              allowPrograms: it.required,
              allowLibraries: it.allowLibraries,
              staged: staged,
              keepRel: keepRel,
              cancel: job.onCancel,
            );
            staged.absorb(
              files: res.files,
              executables: res.executables,
              bytes: res.bytes,
              entries: res.entries,
            );
          } else {
            final src = fs.openRead(file);
            if (src == null) {
              throw DownloadRefused('${a.name} could not be read.');
            }
            try {
              staged.addFileFrom(keepRel, src, allowPrograms: it.required, allowLibraries: it.allowLibraries);
            } finally {
              src.close();
            }
          }
          keptInstalled = keptInstalled || it.keepAs.isNotEmpty;
        } else if (tarKind(a.name) != null) {
          final kindName = tarKind(a.name)!;
          await _unpacking(env, job, it, progressFrac);
          final int n;
          if (useWorker) {
            final res = await unpackItemInWorker(
              kind: 'tar',
              target: target,
              archivePath: file,
              archiveName: a.name,
              item: it,
              allowPrograms: it.required,
              allowLibraries: it.allowLibraries,
              staged: staged,
              tarKindName: kindName,
              cancel: job.onCancel,
              onProgress: (files, bytes) {
                if (!job.cancelled) {
                  job.step('Unpacking ${it.name} ...', progressFrac, detail: '$files files (${formatSize(bytes)})');
                }
              },
            );
            staged.absorb(
              files: res.files,
              executables: res.executables,
              bytes: res.bytes,
              entries: res.entries,
            );
            n = res.count;
          } else {
            final src = fs.openRead(file);
            if (src == null) {
              throw DownloadRefused('${a.name} could not be read.');
            }
            try {
              final compression = switch (kindName) {
                'gz' => TarCompression.gz,
                'bz2' => TarCompression.bz2,
                'xz' => TarCompression.xz,
                _ => TarCompression.none,
              };
              final decoders = <TarCompression, ChunkInflaterFactory>{
                ...appTarDecoders,
                if (env.stream != null) TarCompression.gz: env.stream!,
                ...?env.tarDecoders,
              };
              n = staged.addTarSource(
                src,
                it,
                compression: compression,
                allowPrograms: it.required,
                allowLibraries: it.allowLibraries,
                decoders: decoders,
              );
            } finally {
              src.close();
            }
          }
          job.say('${it.name} ($n files, ${formatSize(a.size)})');
        } else if (isSevenZipName(a.name)) {
          final tool = findSevenZipTool();
          if (tool == null) {
            throw DownloadRefused(_sevenZipRequiredMessage(a.name));
          }
          await _unpacking(env, job, it, progressFrac);
          final n = await extractSevenZip(
            tool: tool,
            archivePath: file,
            item: it,
            staged: staged,
            fs: fs,
            allowPrograms: it.required,
            allowLibraries: it.allowLibraries,
            isCancelled: () => job.cancelled,
            cancel: job.onCancel,
            onProgress: (files, bytes) {
              if (!job.cancelled) {
                job.step('Unpacking ${it.name} ...', progressFrac, detail: '$files files (${formatSize(bytes)})');
              }
            },
          );
          job.say('${it.name} ($n files, ${formatSize(a.size)})');
        } else {
          await _unpacking(env, job, it, progressFrac);
          final int n;
          if (useWorker) {
            final res = await unpackItemInWorker(
              kind: 'zip',
              target: target,
              archivePath: file,
              archiveName: a.name,
              item: it,
              allowPrograms: it.required,
              allowLibraries: it.allowLibraries,
              staged: staged,
              innerName: it.inner,
              cancel: job.onCancel,
              onProgress: (files, bytes) {
                if (!job.cancelled) {
                  job.step('Unpacking ${it.name} ...', progressFrac, detail: '$files files (${formatSize(bytes)})');
                }
              },
            );
            staged.absorb(
              files: res.files,
              executables: res.executables,
              bytes: res.bytes,
              entries: res.entries,
            );
            n = res.count;
          } else {
            final src = fs.openRead(file);
            if (src == null) {
              throw DownloadRefused('${a.name} could not be read.');
            }
            try {
              var count = staged.addZipSource(src, it, env.inflate, allowPrograms: it.required, allowLibraries: it.allowLibraries, stream: env.stream);
              if (it.inner.isNotEmpty) {
                // the archive holds the program as a zip of its own (Unvanquished: windows-amd64.zip beside pkg/, G33e)
                count += staged.unpackInner(it.inner, it, env.inflate, allowPrograms: it.required, allowLibraries: it.allowLibraries, stream: env.stream);
              }
              n = count;
            } finally {
              src.close();
            }
          }
          job.say('${it.name} ($n files, ${formatSize(a.size)})');
        }
        for (final rel in staged.files) {
          if (!stagedBefore.contains(rel) && _needsMotw(rel)) {
            motwUrlByRel[rel] = a.url;
          }
        }
        if (!fromCache && cachePath != null) {
          try {
            fs.mkdirs(cacheDir);
            if (fs.exists(cachePath)) {
              fs.delete(cachePath);
            }
            await moveFileAsync(fs, file, cachePath, cancel: job.onCancel);
            savedToCache = true;
            _pruneExtraCache(fs, cacheDir, keep: cacheName!, maxBytes: env.extraCacheMaxBytes);
          } on Object {
            // best-effort caching: fall back to deleting the temporary download in finally
          }
        }
      } finally {
        if (!fromCache && !savedToCache && fs.exists(file)) {
          try {
            fs.delete(file);
          } on Object {
            // best-effort cleanup: never mask an error already being thrown
          }
        }
      }
    }
    if (job.cancelled) {
      throw const DownloadRefused('Cancelled.');
    }
    fs.mkdirs(target);
    if (_canUseWorker(env)) {
      await commitStagedInWorker(target: target, staged: staged, cancel: job.onCancel);
    } else {
      staged.commit();
    }
    committed = true;
    for (final rel in staged.files) {
      if (_needsMotw(rel) || staged.executables.contains(rel)) {
        fs.markDownloaded(pjoin(target, rel), hostUrl: motwUrlByRel[rel] ?? clientAsset?.url);
      }
    }
    if (!hadFiles && !fs.exists(pjoin(target, gameMarker))) {
      fs.writeAtomic(pjoin(target, gameMarker), utf8.encode(plan.game.key));
    }
    // The client is in its folder from here on: a game-data copy that stops (Cancel, a read error, nothing to copy)
    // has taken back its own files, and the entry is written all the same, so no install is left without one.
    String? dataProblem;
    if (shouldCopyData) {
      try {
        await copyGameDataFiles(
          fs: fs,
          spec: dataSpec,
          sourcePath: copySource,
          target: target,
          job: job,
          progressStart: downloadScale,
          progressEnd: 0.99,
          clockMs: env.clockMs,
        );
      } on Object catch (e) {
        dataProblem = plainReason(e);
        job
          ..say(dataProblem, error: true)
          ..say('Game files were not copied. The client is installed without them.', error: true);
      }
    }
    var resolvedExe = m.exe.isNotEmpty ? pjoin(target, m.exe) : '';
    if (resolvedExe.isNotEmpty && !fs.exists(resolvedExe)) {
      // the archive keeps the program in a folder of its own: the entry starts it there
      final found = findProgram(fs, target, pname(m.exe));
      resolvedExe = found ?? '';
      if (found != null) {
        job.say('Game executable: $found');
      } else if (m.client != null && m.client!.manual) {
        final pg = m.client!.page;
        job.say(
          pg != null && pg.isNotEmpty
              ? 'Copy ${m.exe} from $pg into $target, then choose it in Options.'
              : 'Copy ${m.exe} into $target, then choose it in Options.',
        );
      } else {
        job.say('No ${m.exe} in the install folder: choose the program in Options.', error: true);
      }
    }
    final normTarget = pnorm(target).toLowerCase();
    final normExe = resolvedExe.isNotEmpty ? pnorm(resolvedExe).toLowerCase() : '';
    final manifestMod = m.options.isEmpty ? '' : env.library.modOf(LibraryEntry(id: '')..launchOptions = m.options).toLowerCase();
    bool baseMatch(LibraryEntry e) {
      final entryMod = env.library.modOf(e).toLowerCase();
      if (e.gameKey != plan.game.key || (entryMod.isNotEmpty && entryMod != manifestMod)) {
        return false;
      }
      return pnorm(e.path).toLowerCase() == normTarget;
    }

    LibraryEntry? findReuse() {
      if (existing != null) {
        return existing;
      }
      if (normExe.isNotEmpty) {
        final byExe = env.library.entries
            .where((e) => baseMatch(e) && pnorm(e.exePath).toLowerCase() == normExe)
            .firstOrNull;
        if (byExe != null) {
          return byExe;
        }
      }
      if (m.name.isNotEmpty) {
        final wantClient = m.name.toLowerCase();
        return env.library.entries.where((e) {
          if (!baseMatch(e) || e.clientName.toLowerCase() != wantClient) {
            return false;
          }
          final exe = e.exePath.trim();
          return exe.isEmpty || !fs.exists(exe);
        }).firstOrNull;
      }
      return null;
    }

    final reuse = findReuse();
    final g = reuse ?? (LibraryEntry(id: env.newId())..title = plan.game.name);
    g
      ..gameKey = plan.game.key
      ..path = target
      ..clientName = m.name
      ..incomplete = false;
    if (m.exe.isNotEmpty) {
      g.exePath = resolvedExe;
    }
    if (m.startInInstall) {
      // the engine reads its data from the top of the install folder, its program lies below it (G34b)
      g.workingDirectory = target;
    }
    if (env.runnableBatch != null || env.runnable != null) {
      final marked = <String>{};
      final toMark = <String>[];
      for (final rel in staged.executables) {
        final p = pjoin(target, rel);
        final key = pnorm(p).toLowerCase();
        if (marked.add(key)) {
          toMark.add(p);
        }
      }
      if (g.exePath.isNotEmpty && marked.add(pnorm(g.exePath).toLowerCase())) {
        toMark.add(g.exePath);
      }
      if (toMark.isNotEmpty) {
        if (env.runnableBatch != null) {
          try {
            await env.runnableBatch!(toMark);
          } on Object catch (e) {
            job.say('Could not mark installed programs as executable: ${plainReason(e)}', error: true);
          }
        } else {
          for (final p in toMark) {
            try {
              await env.runnable!(p);
            } on Object catch (e) {
              job.say('Could not mark $p as a program: ${plainReason(e)}', error: true);
            }
          }
        }
      }
    }
    for (final l in afterInstall(fs, g, m, keptItemInstalled: keptInstalled)) {
      job.say(l);
    }
    g
      ..clientSource = spec
      ..clientRelease = clientAsset?.release ?? ''
      ..clientSha = clientAsset?.sha256 ?? '';
    if (reuse == null || env.library.byId(reuse.id) == null) {
      env.library.add(g);
    } else {
      env.library.save();
    }
    job.say('Installed.');
    job.finish(problem: dataProblem);
    return g;
  } on Object catch (e) {
    if (staged != null) {
      await tryDeleteOwnedStageDirAsync(fs, staged.stage);
      final legacySevenZipStage = '${staged.stage}.7z';
      if (isMarkedStageDir(fs, legacySevenZipStage)) {
        await tryDeleteOwnedStageDirAsync(fs, legacySevenZipStage);
      }
    }
    if (!committed && existing == null && !hadFiles && fs.dirExists(target)) {
      try {
        if (fs.files(target).isEmpty && fs.dirs(target).isEmpty) {
          await deleteTreeAsync(fs, target);
        }
      } on Object {
        // best-effort cleanup of an empty install folder
      }
    }
    final why = plainReason(e);
    job.say(why, error: true);
    job.finish(problem: why);
    return null;
  }
}

const String _extraCacheOrderFile = '.order.txt';
final RegExp _sha256HexRx = RegExp(r'^[0-9a-f]{64}$');
final RegExp _safeCacheBaseRx = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._\-+]{0,119}$');

String _extraCacheDirOf(InstallEnv env) {
  final explicit = env.extraCacheDir;
  if (explicit != null) {
    return explicit.trim();
  }
  final root = env.library.folder.trim();
  return root.isEmpty ? '' : pjoin(pjoin(root, 'cache'), 'extras');
}

String? _extraCacheName(ClientItem it, ReleaseAsset a, {required int maxItemBytes}) {
  if (it.required || it.installer || maxItemBytes <= 0) {
    return null;
  }
  final digest = a.sha256.trim().toLowerCase();
  if (!_sha256HexRx.hasMatch(digest)) {
    return null;
  }
  if (a.size < 0 || a.size > maxItemBytes) {
    return null;
  }
  final rawBase = pname(a.name).trim();
  final safeBase = _safeCacheBaseRx.hasMatch(rawBase) && !rawBase.contains('..') ? rawBase : 'asset.bin';
  return '$digest-$safeBase';
}

bool _canUseWorker(InstallEnv env) =>
    unwrapLibFs(env.fs) is IoLibFs &&
    identical(env.inflate, lanInflate) &&
    (env.stream == null || identical(env.stream, ioChunkInflater)) &&
    (env.tarDecoders == null || identical(env.tarDecoders, appTarDecoders));

Future<bool> _verifyFileSha256Async(
  LibFs fs,
  String path,
  String wantSha256, {
  int expectedSize = 0,
  Future<void>? cancel,
}) async {
  if (unwrapLibFs(fs) is IoLibFs) {
    return verifyFileSha256OffThread(path, wantSha256, expectedSize: expectedSize, cancel: cancel);
  }
  return _verifyFileSha256(fs, path, wantSha256, expectedSize: expectedSize);
}

bool _verifyFileSha256(LibFs fs, String path, String wantSha256, {int expectedSize = 0}) {
  final sz = fs.size(path);
  if (sz == null) {
    return false;
  }
  if (expectedSize > 0 && sz != expectedSize) {
    return false;
  }
  final src = fs.openRead(path);
  if (src == null) {
    return false;
  }
  try {
    if (expectedSize > 0 && src.length != expectedSize) {
      return false;
    }
    final h = Sha256Hasher();
    for (var at = 0; at < src.length; at += 1 << 20) {
      final n = src.length - at < 1 << 20 ? src.length - at : 1 << 20;
      final chunk = src.read(at, n);
      if (chunk.length != n) {
        return false;
      }
      h.add(chunk);
    }
    return hexOf(h.close()) == wantSha256;
  } on Object {
    return false;
  } finally {
    src.close();
  }
}

List<String> _readExtraCacheOrder(LibFs fs, String dir) {
  final raw = fs.read(pjoin(dir, _extraCacheOrderFile), max: 64 * 1024);
  if (raw == null) {
    return <String>[];
  }
  return [
    for (final l in utf8.decode(raw, allowMalformed: true).split('\n'))
      if (l.trim().isNotEmpty && l.trim() != _extraCacheOrderFile) l.trim(),
  ];
}

void _writeExtraCacheOrder(LibFs fs, String dir, List<String> order) {
  try {
    fs.mkdirs(dir);
    fs.writeAtomic(pjoin(dir, _extraCacheOrderFile), utf8.encode(order.join('\n')));
  } on Object {
    // best-effort LRU metadata
  }
}

void _touchExtraCacheOrder(LibFs fs, String dir, String name) {
  final order = _readExtraCacheOrder(fs, dir)..remove(name)..add(name);
  _writeExtraCacheOrder(fs, dir, order);
}

int _fileModifiedMs(String path) {
  try {
    final stat = FileStat.statSync(path);
    if (stat.type == FileSystemEntityType.file) {
      return stat.modified.millisecondsSinceEpoch;
    }
  } on Object {
    // virtual/in-memory filesystem
  }
  return 0;
}

void _pruneExtraCache(LibFs fs, String dir, {required String keep, required int maxBytes}) {
  final present = [
    for (final f in fs.files(dir))
      if (f != _extraCacheOrderFile) f,
  ];
  final order = _readExtraCacheOrder(fs, dir)
    ..removeWhere((n) => !present.contains(n))
    ..remove(keep);
  order.add(keep);
  final rank = <String, int>{for (var i = 0; i < order.length; i++) order[i]: i};
  final sizes = <String, int>{for (final f in present) f: fs.size(pjoin(dir, f)) ?? 0};
  var total = sizes.values.fold<int>(0, (a, b) => a + b);
  if (maxBytes >= 0 && total > maxBytes) {
    final victims = [
      for (final f in present)
        if (f != keep) f,
    ]..sort((a, b) {
        final ra = rank[a] ?? -1;
        final rb = rank[b] ?? -1;
        if (ra != rb) {
          return ra.compareTo(rb);
        }
        final ma = _fileModifiedMs(pjoin(dir, a));
        final mb = _fileModifiedMs(pjoin(dir, b));
        return ma != mb ? ma.compareTo(mb) : a.compareTo(b);
      });
    for (final v in victims) {
      if (total <= maxBytes) {
        break;
      }
      try {
        fs.delete(pjoin(dir, v));
        total -= sizes[v] ?? 0;
        order.remove(v);
      } on Object {
        // skip undeletable cache file
      }
    }
  }
  _writeExtraCacheOrder(fs, dir, order);
}

/// GD8d: the unpack of an archive is said in the log and the status, and drawn, before it holds the isolate.
Future<void> _unpacking(InstallEnv env, JobState job, ClientItem it, double f) async {
  if (job.cancelled) {
    throw const DownloadRefused('Cancelled.');
  }
  job
    ..say('Unpacking ${it.name} ...')
    ..step('Unpacking ${it.name} ...', f);
  await env.paint?.call();
}

/// True when [path] is an executable, DLL, or script that should receive Windows Mark-of-the-Web.
bool _needsMotw(String path) => blockedExtensions.contains(pext(path));

/// System extractor type for .7z archives.
enum SevenZipToolKind { sevenZip, bsdtar }

/// Resolved system executable capable of inspecting and extracting .7z archives.
class SevenZipTool {
  const SevenZipTool(this.kind, this.executable);
  final SevenZipToolKind kind;
  final String executable;
}

/// Optional test hook overriding system .7z tool discovery.
@visibleForTesting
SevenZipTool? Function()? debugFindSevenZipTool;

/// Optional test hook overriding the detected outdated 7-Zip version string.
@visibleForTesting
String? Function()? debugOutdatedSevenZipVersion;

/// Optional test hook injecting OS, candidate paths, and process probe results into [findSevenZipTool].
@visibleForTesting
({
  bool isWindows,
  List<String> Function() sevenZipCandidates,
  List<String> Function() bsdtarCandidates,
  ({int exitCode, String stdout, String stderr})? Function(String exe, List<String> args) run,
})? debugSevenZipProbe;

SevenZipTool? _cachedSevenZipTool;
String? _outdatedSevenZipVersion;

/// Resets the cached result of [findSevenZipTool] (for tests).
@visibleForTesting
void resetSevenZipToolCache() {
  _cachedSevenZipTool = null;
  _outdatedSevenZipVersion = null;
}

/// Returns the version string of an older Windows 7-Zip binary rejected by [findSevenZipTool], or null.
String? outdatedSevenZipVersion() {
  final override = debugOutdatedSevenZipVersion;
  if (override != null) {
    return override();
  }
  return _outdatedSevenZipVersion;
}

String _sevenZipRequiredMessage(String archiveName) {
  final oldVer = outdatedSevenZipVersion();
  if (oldVer != null) {
    return '$archiveName: 7-Zip 26.06 or newer is required to unpack .7z archives (found $oldVer). Update 7-Zip or download from the release page instead.';
  }
  return '$archiveName: 7-Zip 26.06 or newer is required to unpack .7z archives. Install 7-Zip or download from the release page instead.';
}

/// Standard 6-byte `.7z` signature header (`37 7A BC AF 27 1C`).
const List<int> sevenZipMagic = <int>[0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C];

/// True when [header] begins with the 6-byte `.7z` magic signature.
bool hasSevenZipMagic(List<int> header) {
  if (header.length < sevenZipMagic.length) {
    return false;
  }
  for (var i = 0; i < sevenZipMagic.length; i++) {
    if (header[i] != sevenZipMagic[i]) {
      return false;
    }
  }
  return true;
}

/// Minimum required 7-Zip version on Windows (26.06).
const (int, int) minSevenZipVersion = (26, 6);

/// True when `(major, minor)` meets or exceeds 7-Zip 26.06.
bool isSevenZipVersionSupported(int major, int minor) =>
    major > minSevenZipVersion.$1 || (major == minSevenZipVersion.$1 && minor >= minSevenZipVersion.$2);

String _formatSevenZipVersion(int major, int minor) => '$major.${minor.toString().padLeft(2, '0')}';

/// Parses `7z i` output to verify both the CLI executable version and any loaded library versions (`7z.dll` / `7z.so`).
({(int, int)? cli, List<(int, int)> libs, bool supported, String? foundVersion}) parseSevenZipVersionOutput(String output) {
  final cliMatch = RegExp(r'7-Zip(?:\s+(?:\([^)]+\)|\[[^\]]+\]))*\s+(\d+)\.(\d+)', caseSensitive: false).firstMatch(output);
  final cli = cliMatch == null
      ? null
      : (int.tryParse(cliMatch.group(1)!) ?? 0, int.tryParse(cliMatch.group(2)!) ?? 0);
  final libs = <(int, int)>[];
  var inLibs = false;
  var sawLibsHeader = false;
  final sectionHeaderRx = RegExp(r'^[A-Za-z][A-Za-z0-9 _\-]*:$');
  for (final raw in const LineSplitter().convert(output)) {
    final trimmed = raw.trim();
    if (trimmed == 'Libs:') {
      inLibs = true;
      sawLibsHeader = true;
      continue;
    }
    if (inLibs) {
      if (trimmed.isEmpty) {
        if (libs.isNotEmpty) {
          inLibs = false;
        }
        continue;
      }
      if (sectionHeaderRx.hasMatch(trimmed)) {
        inLibs = false;
        continue;
      }
      final lm = RegExp(r'^\d+\s*:\s*(\d+)\.(\d+)\s*:').firstMatch(trimmed);
      if (lm != null) {
        libs.add((int.tryParse(lm.group(1)!) ?? 0, int.tryParse(lm.group(2)!) ?? 0));
      } else {
        return (
          cli: cli,
          libs: libs,
          supported: false,
          foundVersion: cli == null ? null : _formatSevenZipVersion(cli.$1, cli.$2),
        );
      }
    }
  }
  if (cli == null) {
    return (cli: null, libs: libs, supported: false, foundVersion: null);
  }
  if (sawLibsHeader && libs.isEmpty) {
    return (cli: cli, libs: libs, supported: false, foundVersion: _formatSevenZipVersion(cli.$1, cli.$2));
  }
  if (!isSevenZipVersionSupported(cli.$1, cli.$2)) {
    return (cli: cli, libs: libs, supported: false, foundVersion: _formatSevenZipVersion(cli.$1, cli.$2));
  }
  for (final lib in libs) {
    if (!isSevenZipVersionSupported(lib.$1, lib.$2)) {
      return (cli: cli, libs: libs, supported: false, foundVersion: _formatSevenZipVersion(lib.$1, lib.$2));
    }
  }
  return (cli: cli, libs: libs, supported: true, foundVersion: _formatSevenZipVersion(cli.$1, cli.$2));
}

/// Builds argv for `7z l` with explicit `-t7z` format pinning.
List<String> sevenZipListArgs(String archivePath) =>
    <String>['l', '-t7z', '-slt', '-ba', '-p', '-sccUTF-8', '--', archivePath];

/// Builds argv for `7z x` with explicit `-t7z` and link/ADS extraction disabled.
List<String> sevenZipExtractArgs(String archivePath, String extractDir, {required bool isWindows}) => <String>[
      'x',
      '-t7z',
      '-y',
      '-bd',
      '-p',
      '-sccUTF-8',
      if (isWindows) '-sns-',
      '-snl-',
      '-snh-',
      '-o$extractDir',
      '--',
      archivePath,
    ];

/// Builds argv for `bsdtar` extraction, disabling owner/permission restoration on Linux.
List<String> bsdtarExtractArgs(String archivePath, String extractDir, {required bool isWindows}) => <String>[
      if (!isWindows) ...const <String>['--no-same-owner', '--no-same-permissions'],
      '-xf',
      archivePath,
      '-C',
      extractDir,
    ];

/// True when [nameOrUrl] ends with `.7z` (ignoring URL query parameters).
bool isSevenZipName(String nameOrUrl) {
  final u = Uri.tryParse(nameOrUrl);
  final path = (u != null && u.path.isNotEmpty ? u.path : nameOrUrl).toLowerCase();
  return path.endsWith('.7z');
}

/// True when a `tar --version` string reports libarchive 3.6 or newer.
bool parseLibarchiveSupportsSevenZip(String versionOutput) {
  final m = RegExp(r'libarchive\s+(\d+)\.(\d+)', caseSensitive: false).firstMatch(versionOutput);
  if (m == null) {
    return false;
  }
  final major = int.tryParse(m.group(1)!) ?? 0;
  final minor = int.tryParse(m.group(2)!) ?? 0;
  return major > 3 || (major == 3 && minor >= 6);
}

/// Extracts `Path64` (preferred) or `Path` from Windows `reg query` stdout.
String? parseRegQueryPathValue(String stdout) {
  String? path64;
  String? path32;
  for (final raw in const LineSplitter().convert(stdout)) {
    final m = RegExp(r'^\s*(Path64|Path)\s+REG_(?:EXPAND_)?SZ\s+(.+?)\s*$', caseSensitive: false).firstMatch(raw);
    if (m == null) {
      continue;
    }
    final key = m.group(1)!.toLowerCase();
    final val = m.group(2)!.trim();
    if (val.isEmpty) {
      continue;
    }
    if (key == 'path64') {
      path64 ??= val;
    } else {
      path32 ??= val;
    }
  }
  return path64 ?? path32;
}

List<String> _findAllOnPath(List<String> names, {required bool windows}) {
  final rawPath = Platform.environment['PATH'] ?? Platform.environment['Path'] ?? '';
  if (rawPath.isEmpty) {
    return const <String>[];
  }
  final sep = windows ? ';' : ':';
  final dirs = rawPath.split(sep).map((d) => d.trim().replaceAll('"', '')).where((d) => d.isNotEmpty && isRooted(d));
  final out = <String>[];
  for (final name in names) {
    for (final dir in dirs) {
      final candidate = pjoin(dir, name);
      try {
        if (File(candidate).existsSync()) {
          out.add(candidate);
        }
      } on Object {
        // ignore unreadable PATH entry
      }
    }
  }
  return out;
}

String? _findWindowsRegistrySevenZipKey(String regKey) {
  final sysRoot = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  final regExe = pjoin(pjoin(sysRoot, 'System32'), 'reg.exe');
  if (!File(regExe).existsSync()) {
    return null;
  }
  try {
    final res = Process.runSync(regExe, <String>['query', regKey]);
    if (res.exitCode != 0) {
      return null;
    }
    final dir = parseRegQueryPathValue('${res.stdout}');
    if (dir == null || dir.isEmpty) {
      return null;
    }
    final exe = pjoin(dir, '7z.exe');
    if (File(exe).existsSync()) {
      return exe;
    }
  } on Object {
    // ignore missing reg or inaccessible key
  }
  return null;
}

/// Returns ordered Windows 7-Zip candidate paths: HKLM, Program Files, HKCU, then PATH.
List<String> _windowsSevenZipCandidates() {
  final out = <String>[];
  final seen = <String>{};
  void addIfExists(String? path) {
    if (path == null || path.isEmpty) {
      return;
    }
    final key = pnorm(path).toLowerCase();
    if (!seen.add(key)) {
      return;
    }
    try {
      if (File(path).existsSync()) {
        out.add(path);
      }
    } on Object {
      // ignore inaccessible path
    }
  }

  addIfExists(_findWindowsRegistrySevenZipKey(r'HKLM\SOFTWARE\7-Zip'));
  final pf64 = Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
  final pf32 = Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';
  addIfExists(pjoin(pjoin(pf64, '7-Zip'), '7z.exe'));
  addIfExists(pjoin(pjoin(pf32, '7-Zip'), '7z.exe'));
  addIfExists(_findWindowsRegistrySevenZipKey(r'HKCU\SOFTWARE\7-Zip'));
  for (final onPath in _findAllOnPath(const <String>['7z.exe', '7zz.exe', '7za.exe'], windows: true)) {
    addIfExists(onPath);
  }
  return out;
}

({int exitCode, String stdout, String stderr})? _runSevenZipProbeSync(String exe, List<String> args) {
  try {
    final res = Process.runSync(exe, args);
    return (exitCode: res.exitCode, stdout: '${res.stdout}', stderr: '${res.stderr}');
  } on Object {
    return null;
  }
}

bool _probeSevenZipVersion(
  String exe,
  ({int exitCode, String stdout, String stderr})? Function(String exe, List<String> args) run,
) {
  final res = run(exe, const <String>['i']);
  if (res == null || res.exitCode != 0) {
    return false;
  }
  final parsed = parseSevenZipVersionOutput('${res.stdout}\n${res.stderr}');
  if (parsed.supported) {
    return true;
  }
  if (parsed.foundVersion != null) {
    _outdatedSevenZipVersion ??= parsed.foundVersion;
  }
  return false;
}

/// Finds a system `.7z` extractor:
/// - Windows: 7-Zip >= 26.06 (HKLM, Program Files, HKCU, PATH), then System32 `tar.exe` with libarchive >= 3.6.
/// - Linux: 7-Zip >= 26.06 (`7zz`, `7z`, `7za`), then `bsdtar` (libarchive >= 3.6) on PATH.
/// Caches only successful discoveries so installing or upgrading a tool works without restarting.
SevenZipTool? findSevenZipTool() {
  final override = debugFindSevenZipTool;
  if (override != null) {
    return override();
  }
  if (CheckRun.current.on) {
    return null;
  }
  final cached = _cachedSevenZipTool;
  if (cached != null) {
    return cached;
  }
  _outdatedSevenZipVersion = null;
  final probe = debugSevenZipProbe;
  final isWindows = probe?.isWindows ?? Platform.isWindows;
  final run = probe?.run ?? _runSevenZipProbeSync;
  final sevenCandidates = probe != null
      ? probe.sevenZipCandidates()
      : (isWindows ? _windowsSevenZipCandidates() : _findAllOnPath(const <String>['7zz', '7z', '7za'], windows: false));
  for (final candidate in sevenCandidates) {
    if (_probeSevenZipVersion(candidate, run)) {
      _outdatedSevenZipVersion = null;
      return _cachedSevenZipTool = SevenZipTool(SevenZipToolKind.sevenZip, candidate);
    }
  }
  final bsdtarCandidates = probe != null
      ? probe.bsdtarCandidates()
      : (isWindows
          ? (() {
              final sysRoot = Platform.environment['SystemRoot'] ?? r'C:\Windows';
              final tarExe = pjoin(pjoin(sysRoot, 'System32'), 'tar.exe');
              return File(tarExe).existsSync() ? <String>[tarExe] : const <String>[];
            })()
          : _findAllOnPath(const <String>['bsdtar'], windows: false));
  for (final tarExe in bsdtarCandidates) {
    final res = run(tarExe, const <String>['--version']);
    if (res != null && res.exitCode == 0 && parseLibarchiveSupportsSevenZip('${res.stdout}\n${res.stderr}')) {
      _outdatedSevenZipVersion = null;
      return _cachedSevenZipTool = SevenZipTool(SevenZipToolKind.bsdtar, tarExe);
    }
  }
  return null;
}

/// Validates a raw archive entry path before extraction, delegating segment checks to [safeRelative].
void validateRawArchiveEntryPath(String rawPath) {
  if (rawPath.isEmpty || rawPath.codeUnits.any((c) => c < 0x20 || c == 0x7F)) {
    throw DownloadRefused('Path not safe: $rawPath');
  }
  if (rawPath.startsWith('/') || rawPath.startsWith(r'\') || rawPath.contains(':')) {
    throw DownloadRefused('Path not safe: $rawPath');
  }
  var norm = rawPath.replaceAll(r'\', '/');
  if (norm.endsWith('/')) {
    norm = norm.substring(0, norm.length - 1);
  }
  if (norm.startsWith('./')) {
    norm = norm.substring(2);
  }
  if (norm.isEmpty || !safeRelative(norm)) {
    throw DownloadRefused('Path not safe: $rawPath');
  }
}

const Set<String> _sevenZipSecurityFields = <String>{
  'path',
  'size',
  'packed size',
  'folder',
  'attributes',
  'encrypted',
  'symbolic link',
  'hard link',
  'anti',
  'alternate stream',
  'host os',
  'method',
};

/// Validates `7z l -t7z -slt -ba` output before extraction, checking path traversal, symlinks, encryption,
/// missing or duplicate security fields, and safety caps.
int validateSevenZipSltListing(
  String output,
  ClientItem item, {
  bool allowPrograms = false,
  bool allowLibraries = false,
  int existingFiles = 0,
  int existingBytes = 0,
}) {
  var entries = existingFiles;
  var totalBytes = existingBytes;
  var fileCount = 0;
  final current = <String, String>{};
  final seenSecurityKeys = <String>{};

  void flush() {
    if (current.isEmpty) {
      return;
    }
    final rawPath = current['path'] ?? '';
    if (rawPath.isEmpty) {
      throw DownloadRefused('${item.name}: .7z listing stanza is missing Path.');
    }
    validateRawArchiveEntryPath(rawPath);
    if ((current['encrypted'] ?? '').trim() == '+') {
      throw DownloadRefused('${item.name}: encrypted .7z archives are not supported.');
    }
    if ((current['anti'] ?? '').trim() == '+' || (current['alternate stream'] ?? '').trim() == '+') {
      throw DownloadRefused('Path not safe: $rawPath');
    }
    final sym = (current['symbolic link'] ?? '').trim();
    final hard = (current['hard link'] ?? '').trim();
    final attrs = (current['attributes'] ?? '').trim();
    final isUnixLink = attrs.split(' ').any((tok) => tok.startsWith('l'));
    final isWinReparse = attrs.split(' ').first.contains('L');
    if (sym.isNotEmpty || hard.isNotEmpty || isUnixLink || isWinReparse) {
      throw DownloadRefused('Path not safe: $rawPath');
    }
    final isDir = (current['folder'] ?? '').trim() == '+' ||
        attrs.split(' ').first.contains('D') ||
        rawPath.endsWith('/') ||
        rawPath.endsWith(r'\');
    entries++;
    if (entries > maxUnpackedFiles) {
      throw const DownloadRefused('Too many files.');
    }
    if (!isDir) {
      final sizeStr = (current['size'] ?? '').trim();
      if (sizeStr.isEmpty) {
        throw DownloadRefused('${item.name}: missing .7z entry size for $rawPath.');
      }
      final size = int.tryParse(sizeStr);
      if (size == null || size < 0) {
        throw DownloadRefused('${item.name}: unreadable .7z entry size for $rawPath.');
      }
      if (size > maxZipEntryBytes) {
        throw DownloadRefused('${item.name}: an entry is bigger than allowed.');
      }
      totalBytes += size;
      if (totalBytes > maxUnpackedBytes) {
        throw const DownloadRefused('The packages are bigger than allowed.');
      }
      final rel = placeEntry(item, rawPath, allowPrograms: allowPrograms, allowLibraries: allowLibraries || item.allowLibraries);
      if (rel != null && !safeRelative(rel)) {
        throw DownloadRefused('Path not safe: $rawPath');
      }
      fileCount++;
    }
    current.clear();
    seenSecurityKeys.clear();
  }

  for (final line in const LineSplitter().convert(output)) {
    if (line.trim().isEmpty) {
      flush();
      continue;
    }
    final eqWithSpace = line.indexOf(' = ');
    final String key;
    final String val;
    if (eqWithSpace > 0) {
      key = line.substring(0, eqWithSpace).trim();
      val = line.substring(eqWithSpace + 3);
    } else if (line.endsWith(' =') && line.length > 2) {
      key = line.substring(0, line.length - 2).trim();
      val = '';
    } else {
      continue;
    }
    final lowerKey = key.toLowerCase();
    if (_sevenZipSecurityFields.contains(lowerKey) && !seenSecurityKeys.add(lowerKey)) {
      throw DownloadRefused('${item.name}: duplicate .7z listing field $key.');
    }
    current[lowerKey] = val;
  }
  flush();
  return fileCount;
}

final RegExp _bsdtarMonthRx = RegExp(r'^(?:\p{L}{2,12}\.?|\d{1,2}\u6708)$', unicode: true);
final RegExp _bsdtarIsoDateRx = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final RegExp _bsdtarDayRx = RegExp(r'^\d{1,2}\.?$');
final RegExp _bsdtarTimeOrYearRx = RegExp(r'^(?:\d{1,2}:\d{2}|\d{4})$');

/// Parses the byte size token preceding the date field on a `bsdtar -tvf` listing line,
/// supporting English, ISO, and localized month names (such as German `Dez` or `Mär`).
int? parseBsdtarLineSize(List<String> parts) {
  for (var i = 5; i < parts.length; i++) {
    if (_bsdtarIsoDateRx.hasMatch(parts[i])) {
      final sz = int.tryParse(parts[i - 1]);
      if (sz != null && sz >= 0) {
        return sz;
      }
    }
    if (_bsdtarMonthRx.hasMatch(parts[i])) {
      // Standard "Mon DD HH:MM" / "Mon DD YYYY"
      if (i + 2 < parts.length && _bsdtarDayRx.hasMatch(parts[i + 1]) && _bsdtarTimeOrYearRx.hasMatch(parts[i + 2])) {
        final sz = int.tryParse(parts[i - 1]);
        if (sz != null && sz >= 0) {
          return sz;
        }
      }
      // Alternate "DD Mon HH:MM" / "DD Mon YYYY"
      if (i >= 6 && _bsdtarDayRx.hasMatch(parts[i - 1]) && i + 1 < parts.length && _bsdtarTimeOrYearRx.hasMatch(parts[i + 1])) {
        final sz = int.tryParse(parts[i - 2]);
        if (sz != null && sz >= 0) {
          return sz;
        }
      }
    }
  }
  return parts.length >= 5 ? int.tryParse(parts[4]) : null;
}

/// Validates `bsdtar -tvf` and `-tf` outputs before extraction, checking entry count parity,
/// raw trailing-space paths, path traversal, symlinks, and safety caps.
int validateBsdtarListing(
  String tvfOutput,
  String tfOutput,
  ClientItem item, {
  bool allowPrograms = false,
  bool allowLibraries = false,
  int existingFiles = 0,
  int existingBytes = 0,
}) {
  var entries = existingFiles;
  var totalBytes = existingBytes;
  var fileCount = 0;
  var tvfEntries = 0;

  for (final rawLine in const LineSplitter().convert(tvfOutput)) {
    if (rawLine.isEmpty) {
      continue;
    }
    final typeChar = rawLine[0];
    if (typeChar != '-' && typeChar != 'd') {
      throw DownloadRefused('Path not safe: $rawLine');
    }
    final parts = rawLine.trimRight().split(RegExp(r'\s+'));
    if (parts.length < 5) {
      throw DownloadRefused('${item.name}: unreadable .7z listing line.');
    }
    tvfEntries++;
    entries++;
    if (entries > maxUnpackedFiles) {
      throw const DownloadRefused('Too many files.');
    }
    if (typeChar == '-') {
      final size = parseBsdtarLineSize(parts);
      if (size == null || size < 0) {
        throw DownloadRefused('${item.name}: unreadable .7z entry size.');
      }
      if (size > maxZipEntryBytes) {
        throw DownloadRefused('${item.name}: an entry is bigger than allowed.');
      }
      totalBytes += size;
      if (totalBytes > maxUnpackedBytes) {
        throw const DownloadRefused('The packages are bigger than allowed.');
      }
      fileCount++;
    }
  }

  var tfEntries = 0;
  for (final rawPath in const LineSplitter().convert(tfOutput)) {
    if (rawPath.isEmpty) {
      continue;
    }
    tfEntries++;
    validateRawArchiveEntryPath(rawPath);
    if (!rawPath.endsWith('/') && !rawPath.endsWith(r'\')) {
      final rel = placeEntry(item, rawPath, allowPrograms: allowPrograms, allowLibraries: allowLibraries || item.allowLibraries);
      if (rel != null && !safeRelative(rel)) {
        throw DownloadRefused('Path not safe: $rawPath');
      }
    }
  }
  if (tvfEntries != tfEntries) {
    throw DownloadRefused('${item.name}: mismatched .7z listing entry counts ($tvfEntries vs $tfEntries).');
  }
  return fileCount;
}

const int _maxExternalOutputBytes = 16 * 1024 * 1024;
const int _maxExternalErrorBytes = 256 * 1024;
const Duration _sevenZipListTimeout = Duration(seconds: 30);
const Duration _sevenZipExtractTimeout = Duration(minutes: 5);

Future<({int exitCode, String stdout, String stderr})> _runExternalProcess(
  String executable,
  List<String> args, {
  required Duration timeout,
  Future<void>? cancel,
  bool Function()? isCancelled,
  bool captureStdout = true,
}) async {
  if (CheckRun.current.on) {
    throw const DownloadRefused(checkRunNote);
  }
  if (isCancelled?.call() ?? false) {
    throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
  }
  final proc = await Process.start(executable, args);
  unawaited(proc.stdin.close().catchError((Object _) {}));

  final outBuf = BytesBuilder(copy: false);
  final errBuf = BytesBuilder(copy: false);
  var outLen = 0;
  var errLen = 0;
  var overflow = false;
  var wasCancelled = false;
  var timedOut = false;

  void killProc() {
    try {
      proc.kill();
    } on Object {
      // process already exited
    }
  }

  final outDone = Completer<void>();
  final errDone = Completer<void>();
  final outSub = proc.stdout.listen(
    (chunk) {
      if (!captureStdout || overflow) {
        return;
      }
      if (outLen + chunk.length > _maxExternalOutputBytes) {
        overflow = true;
        killProc();
        return;
      }
      outLen += chunk.length;
      outBuf.add(chunk);
    },
    onDone: () {
      if (!outDone.isCompleted) {
        outDone.complete();
      }
    },
    onError: (Object _) {
      if (!outDone.isCompleted) {
        outDone.complete();
      }
    },
    cancelOnError: true,
  );
  final errSub = proc.stderr.listen(
    (chunk) {
      if (errLen >= _maxExternalErrorBytes) {
        return;
      }
      final take = errLen + chunk.length > _maxExternalErrorBytes ? _maxExternalErrorBytes - errLen : chunk.length;
      if (take > 0) {
        errLen += take;
        errBuf.add(take == chunk.length ? chunk : chunk.sublist(0, take));
      }
    },
    onDone: () {
      if (!errDone.isCompleted) {
        errDone.complete();
      }
    },
    onError: (Object _) {
      if (!errDone.isCompleted) {
        errDone.complete();
      }
    },
    cancelOnError: true,
  );

  final timer = Timer(timeout, () {
    timedOut = true;
    killProc();
  });
  Timer? cancelPoll;
  if (cancel != null) {
    unawaited(
      cancel.then((_) {
        wasCancelled = true;
        killProc();
      }),
    );
  } else if (isCancelled != null) {
    cancelPoll = Timer.periodic(const Duration(milliseconds: 100), (t) {
      if (isCancelled()) {
        wasCancelled = true;
        t.cancel();
        killProc();
      }
    });
  }

  try {
    final code = await proc.exitCode;
    await Future.wait(<Future<void>>[outDone.future, errDone.future]);
    if (wasCancelled || (isCancelled?.call() ?? false)) {
      throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
    }
    if (overflow) {
      throw const DownloadRefused('Archive listing is larger than allowed.');
    }
    if (timedOut) {
      throw const DownloadRefused('Archive tool timed out.');
    }
    return (
      exitCode: code,
      stdout: captureStdout ? utf8.decode(outBuf.takeBytes(), allowMalformed: true) : '',
      stderr: utf8.decode(errBuf.takeBytes(), allowMalformed: true),
    );
  } finally {
    timer.cancel();
    cancelPoll?.cancel();
    unawaited(outSub.cancel());
    unawaited(errSub.cancel());
  }
}

/// Inspects and unpacks a `.7z` archive into [staged] using [tool], enforcing all path, symlink, and size caps.
Future<int> extractSevenZip({
  required SevenZipTool tool,
  required String archivePath,
  required ClientItem item,
  required StagedFiles staged,
  required LibFs fs,
  bool allowPrograms = false,
  bool allowLibraries = false,
  bool Function()? isCancelled,
  Future<void>? cancel,
  void Function(int files, int bytes)? onProgress,
}) async {
  if (isCancelled?.call() ?? false) {
    throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
  }
  if (CheckRun.current.on) {
    throw const DownloadRefused(checkRunNote);
  }
  final header = fs.head(archivePath, sevenZipMagic.length);
  if (header == null || !hasSevenZipMagic(header)) {
    throw DownloadRefused('${item.name}: not a valid .7z archive.');
  }
  if (tool.kind == SevenZipToolKind.sevenZip) {
    final listRes = await _runExternalProcess(
      tool.executable,
      sevenZipListArgs(archivePath),
      timeout: _sevenZipListTimeout,
      cancel: cancel,
      isCancelled: isCancelled,
    );
    if (listRes.exitCode != 0) {
      throw DownloadRefused('${item.name}: could not inspect .7z archive.');
    }
    validateSevenZipSltListing(
      listRes.stdout,
      item,
      allowPrograms: allowPrograms,
      allowLibraries: allowLibraries,
      existingFiles: staged.entryCount,
      existingBytes: staged.bytes,
    );
  } else {
    final tvfRes = await _runExternalProcess(
      tool.executable,
      <String>['-tvf', archivePath],
      timeout: _sevenZipListTimeout,
      cancel: cancel,
      isCancelled: isCancelled,
    );
    if (tvfRes.exitCode != 0) {
      final err = tvfRes.stderr.toLowerCase();
      if (err.contains('lzma') || err.contains('unsupported')) {
        throw DownloadRefused('${item.name}: system tar cannot unpack this .7z codec. Install 7-Zip or download manually.');
      }
      throw DownloadRefused('${item.name}: could not inspect .7z archive.');
    }
    final tfRes = await _runExternalProcess(
      tool.executable,
      <String>['-tf', archivePath],
      timeout: _sevenZipListTimeout,
      cancel: cancel,
      isCancelled: isCancelled,
    );
    if (tfRes.exitCode != 0) {
      throw DownloadRefused('${item.name}: could not inspect .7z archive.');
    }
    validateBsdtarListing(
      tvfRes.stdout,
      tfRes.stdout,
      item,
      allowPrograms: allowPrograms,
      allowLibraries: allowLibraries,
      existingFiles: staged.entryCount,
      existingBytes: staged.bytes,
    );
  }

  if (!isOwnedStageDir(fs, staged.stage)) {
    throw DownloadRefused('Refusing to use pre-existing folder ${staged.stage} that was not created by reHLSW.', kind: DownloadFailureKind.localDisk);
  }
  fs.mkdirs(staged.stage);
  final stageMarker = pjoin(staged.stage, stageOwnerMarker);
  if (!fs.exists(stageMarker)) {
    final mw = fs.openWrite(stageMarker);
    mw.close();
  }
  final parent = pdir(staged.target);
  if (parent.isNotEmpty && fs.dirExists(parent)) {
    final parentReal = pnorm(fs.realPath(parent));
    final parentPrefix = parentReal.endsWith('/') ? parentReal : '$parentReal/';
    final stageReal = pnorm(fs.realPath(staged.stage));
    if (stageReal == parentReal || !stageReal.startsWith(parentPrefix)) {
      throw DownloadRefused('Path leaves the install folder: ${staged.stage}');
    }
  }
  final stageDirectory = Directory(staged.stage);
  final extractDirectory = stageDirectory.createTempSync('.rehlsw-7z-');
  final extractDir = extractDirectory.path;
  final stageReal = pnorm(fs.realPath(staged.stage));
  final stagePrefix = stageReal.endsWith('/') ? stageReal : '$stageReal/';
  final dirReal = pnorm(fs.realPath(extractDir));
  if (dirReal == stageReal || !dirReal.startsWith(stagePrefix)) {
    try {
      extractDirectory.deleteSync(recursive: true);
    } on Object {
      // best-effort cleanup
    }
    throw DownloadRefused('Path leaves the install folder: $extractDir');
  }
  try {
    final extractRes = tool.kind == SevenZipToolKind.sevenZip
        ? await _runExternalProcess(
            tool.executable,
            sevenZipExtractArgs(archivePath, extractDir, isWindows: Platform.isWindows),
            timeout: _sevenZipExtractTimeout,
            cancel: cancel,
            isCancelled: isCancelled,
            captureStdout: false,
          )
        : await _runExternalProcess(
            tool.executable,
            bsdtarExtractArgs(archivePath, extractDir, isWindows: Platform.isWindows),
            timeout: _sevenZipExtractTimeout,
            cancel: cancel,
            isCancelled: isCancelled,
            captureStdout: false,
          );
    if (extractRes.exitCode != 0) {
      final err = extractRes.stderr.toLowerCase();
      if (tool.kind == SevenZipToolKind.bsdtar && (err.contains('lzma') || err.contains('unsupported'))) {
        throw DownloadRefused('${item.name}: system tar cannot unpack this .7z codec. Install 7-Zip or download manually.');
      }
      throw DownloadRefused('${item.name}: could not unpack .7z archive.');
    }

    final baseNorm = pnorm(extractDir);
    final basePrefix = baseNorm.endsWith('/') ? baseNorm : '$baseNorm/';
    final baseSlash = extractDir.replaceAll(r'\', '/');
    final baseRawPrefix = baseSlash.endsWith('/') ? baseSlash : '$baseSlash/';
    final libs = allowLibraries || item.allowLibraries;
    var count = 0;
    await for (final entity in extractDirectory.list(recursive: true, followLinks: false)) {
      if (isCancelled?.call() ?? false) {
        throw const DownloadRefused('Cancelled.', kind: DownloadFailureKind.cancelled);
      }
      final kind = FileSystemEntity.typeSync(entity.path, followLinks: false);
      if (kind == FileSystemEntityType.link) {
        throw DownloadRefused('Path not safe: ${pname(entity.path)}');
      }
      if (kind != FileSystemEntityType.file) {
        continue;
      }
      final normPath = pnorm(entity.path);
      if (!normPath.startsWith(basePrefix)) {
        throw DownloadRefused('Path not safe: ${entity.path}');
      }
      final entitySlash = entity.path.replaceAll(r'\', '/');
      final rawRel = entitySlash.length > baseRawPrefix.length &&
              entitySlash.substring(0, baseRawPrefix.length).toLowerCase() == baseRawPrefix.toLowerCase()
          ? entitySlash.substring(baseRawPrefix.length)
          : normPath.substring(basePrefix.length);
      validateRawArchiveEntryPath(rawRel);
      final rel = placeEntry(item, rawRel, allowPrograms: allowPrograms, allowLibraries: libs);
      if (rel == null) {
        continue;
      }
      if (!safeRelative(rel)) {
        throw DownloadRefused('Path not safe: $rawRel');
      }
      final src = fs.openRead(entity.path);
      if (src == null) {
        throw DownloadRefused('${item.name}: could not read unpacked file $rawRel.');
      }
      try {
        if (!allowPrograms && !(libs && isSharedLibraryName(rel)) && looksLikeProgram(src.read(0, 4))) {
          continue;
        }
        await staged.addFileFromAsync(
          rel,
          src,
          allowPrograms: allowPrograms,
          allowLibraries: libs,
          cancelled: isCancelled,
          onProgress: onProgress,
        );
      } finally {
        src.close();
      }
      if (!Platform.isWindows && allowPrograms) {
        try {
          if (FileStat.statSync(entity.path).mode & 0x49 != 0) {
            staged.executables.add(rel);
          }
        } on Object {
          // ignore stat errors
        }
      }
      count++;
    }
    return count;
  } finally {
    try {
      if (FileSystemEntity.typeSync(extractDir, followLinks: false) == FileSystemEntityType.directory) {
        await extractDirectory.delete(recursive: true);
      }
    } on Object {
      // best-effort temp cleanup
    }
  }
}

/// An archive the install unpacks: zip, tar, tar.gz, tar.bz2, tar.xz, and 7z (via system 7-Zip/bsdtar).
bool unpackable(String name, {bool allowSevenZip = true}) {
  final n = name.toLowerCase();
  if (n.endsWith('.7z')) {
    return allowSevenZip;
  }
  return !(n.endsWith('.tar.zst') || n.endsWith('.rar'));
}

/// 'tar', 'gz', 'bz2', or 'xz' for a tar archive by its name, else null (a zip).
String? tarKind(String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.tar')) {
    return 'tar';
  }
  if (n.endsWith('.tar.gz') || n.endsWith('.tgz')) {
    return 'gz';
  }
  if (n.endsWith('.tar.bz2') || n.endsWith('.tbz2') || n.endsWith('.tbz')) {
    return 'bz2';
  }
  if (n.endsWith('.tar.xz') || n.endsWith('.txz')) {
    return 'xz';
  }
  return null;
}

ClientItem _withSpec(ClientItem e, String spec) => ClientItem(
  name: e.name,
  url: e.url,
  spec: spec,
  fallbackUrl: spec == e.spec ? e.fallbackUrl : '',
  fallbackSpec: spec == e.spec ? e.fallbackSpec : '',
  fallbackGhSha: spec == e.spec && e.fallbackGhSha,
  required: e.required,
  isDefault: e.isDefault,
  group: e.group,
  only: e.only,
  flatten: e.flatten,
  page: e.page,
  copy: e.copy,
  manual: e.manual,
  keepAs: e.keepAs,
  installer: e.installer,
  noBox: e.noBox,
  eula: e.eula,
  eulaName: e.eulaName,
  eulaStart: e.eulaStart,
  eulaEnd: e.eulaEnd,
  strip: e.strip,
  into: e.into,
  ghSha: e.ghSha,
  rolling: e.rolling,
  inner: e.inner,
  allowLibraries: e.allowLibraries,
);

/// Move library (08 G5): only games reHLSW created move (marker, not added by hand).
List<LibraryEntry> movableGames(Library lib) => [
  for (final g in lib.entries)
    if (!g.manual && g.path.isNotEmpty && lib.fs.dirExists(g.path) && lib.fs.exists(pjoin(g.path, gameMarker))) g,
];

String _trimSlash(String p) => p.replaceFirst(RegExp(r'[/\\]+$'), '');

bool _inside(String child, String parent) => '${pnorm(child).toLowerCase()}/'.startsWith('${pnorm(parent).toLowerCase()}/');

/// The new place checked first (G5): null = ok, else the reason.
String? checkMove(Library lib, String root) {
  if (root.trim().isEmpty || !isRooted(root)) {
    return 'Please choose a folder.';
  }
  // two games whose folders share a name would land in one folder: the second copy overwrites the first
  final sources = <String>{}, targets = <String>{};
  // a link or short name that leads into a game folder would take the copies along when that folder is deleted
  final realRoot = lib.fs.realPath(root);
  for (final g in movableGames(lib)) {
    final gPath = _trimSlash(g.path);
    if (_inside(root, gPath) || _inside(realRoot, gPath) || _inside(realRoot, lib.fs.realPath(gPath))) {
      return 'The new folder is inside the game folder of ${entryName(lib, g)}.';
    }
    final dest = pjoin(root, pname(gPath));
    if (lib.fs.dirExists(dest) && pnorm(dest).toLowerCase() != pnorm(gPath).toLowerCase()) {
      return 'The folder already exists: $dest';
    }
    if (sources.add(pnorm(gPath).toLowerCase()) && !targets.add(pnorm(dest).toLowerCase())) {
      return 'The folder already exists: $dest';
    }
  }
  return null;
}

/// Moves every movable game into [root]: each file copied, checked by size, then the old folder removed; the library is saved
/// after every game; cancel stops between files (a half copy is removed, the original stays). null = done, else the reason.
/// [runnable] gives the execute bit back to moved files whose original had one ([modeOf]: the file's mode bits, 0 when
/// unknown); null on Windows.
Future<String?> moveLibraryTo(
  Library lib,
  String root,
  JobState job, {
  Future<void> Function(List<String> files)? runnable,
  int Function(String path)? modeOf,
}) async {
  final bad = checkMove(lib, root);
  if (bad != null) {
    job.finish(problem: bad);
    return bad;
  }
  final games = movableGames(lib);
  // 08 GD8e: no install, update or uninstall on a moved folder or its new place while the move runs
  List<String> locksOf(LibraryEntry g) {
    final gPath = _trimSlash(g.path);
    return [RunningJobs.folder(gPath), RunningJobs.folder(pjoin(root, pname(gPath)))];
  }
  final locks = [for (final g in games) ...locksOf(g)];
  if (!RunningJobs.take(lib, locks)) {
    var title = '';
    for (final g in games) {
      if (!RunningJobs.take(lib, locksOf(g))) {
        final named = entryName(lib, g);
        title = named.isEmpty ? pname(g.path) : named;
        break;
      }
      RunningJobs.release(lib, locksOf(g));
    }
    final why = '$title is being installed or removed. Wait until it is done.';
    job.finish(problem: why);
    return why;
  }
  try {
    return await _moveGames(lib, root, job, games, runnable, modeOf);
  } finally {
    RunningJobs.release(lib, locks);
  }
}

String _relInside(String p, String base) =>
    (p.length > base.length ? p.substring(base.length) : '').replaceAll(r'\', '/').replaceFirst(RegExp('^/+'), '');

bool _safeRelativeLink(String relDir, String target) {
  if (target.isEmpty || isRooted(target)) {
    return false;
  }
  final stack = <String>[
    for (final s in relDir.split('/'))
      if (s.isNotEmpty && s != '.') s,
  ];
  for (final seg in target.replaceAll(r'\', '/').split('/')) {
    if (seg.isEmpty || seg == '.') {
      continue;
    }
    if (seg == '..') {
      if (stack.isEmpty) {
        return false;
      }
      stack.removeLast();
    } else {
      stack.add(seg);
    }
  }
  return true;
}

Future<String?> _moveGames(
  Library lib,
  String root,
  JobState job,
  List<LibraryEntry> games,
  Future<void> Function(List<String> files)? runnable,
  int Function(String path)? modeOf,
) async {
  final fs = lib.fs;
  final onDisk = unwrapLibFs(fs) is IoLibFs;
  int mode(String p) {
    if (modeOf != null) {
      return modeOf(p);
    }
    if (!onDisk) {
      return 0;
    }
    try {
      return FileStat.statSync(p).mode;
    } on Object {
      return 0;
    }
  }

  // a tree deeper than the walk is not moved at all (its rest would be deleted with the old folder)
  var deep = false;
  // a turn for the window after every 256 file system calls: a library of 100,000 files is one long step otherwise
  var calls = 0;
  Future<void> breathe() async {
    if (++calls % 256 == 0) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<List<String>> dirsOf(String dir, [int depth = 0]) async {
    if (depth > 64) {
      deep = true;
      return const [];
    }
    final out = <String>[];
    for (final d in fs.dirs(dir)) {
      await breathe();
      out.add(pjoin(dir, d));
      out.addAll(await dirsOf(pjoin(dir, d), depth + 1));
    }
    return out;
  }

  final folders = <String, List<String>>{};
  for (final g in games) {
    folders[g.id] = await dirsOf(g.path);
  }
  if (deep) {
    const why = 'A game folder is too deep to move. Nothing was moved.';
    job.finish(problem: why);
    return why;
  }
  final all = <String, List<String>>{};
  final links = <String, List<(String path, String target)>>{};
  String? badLink;
  for (final g in games) {
    final list = <String>[];
    final gameLinks = <(String, String)>[];
    final gSrc = _trimSlash(g.path);
    for (final d in [g.path, ...folders[g.id]!]) {
      await breathe();
      for (final f in fs.files(d)) {
        await breathe();
        list.add(pjoin(d, f));
      }
      if (onDisk) {
        try {
          for (final ent in Directory(d).listSync(followLinks: false)) {
            if (FileSystemEntity.typeSync(ent.path, followLinks: false) == FileSystemEntityType.link) {
              final target = Link(ent.path).targetSync();
              if (!_safeRelativeLink(_relInside(d, gSrc), target)) {
                final named = entryName(lib, g);
                final title = named.isEmpty ? pname(gSrc) : named;
                badLink = 'Cannot move $title because it contains an external symbolic link (${pname(ent.path)}). Nothing was moved.';
                break;
              }
              gameLinks.add((ent.path, target));
            }
          }
        } on FileSystemException {
          // unreadable directory handled during copy
        }
        if (badLink != null) {
          break;
        }
      }
    }
    if (badLink != null) {
      break;
    }
    all[g.id] = list;
    links[g.id] = gameLinks;
  }
  if (badLink != null) {
    job.finish(problem: badLink);
    return badLink;
  }
  var total = 0;
  for (final list in all.values) {
    for (final f in list) {
      await breathe();
      total += fs.size(f) ?? 0;
    }
  }
  var done = 0;
  for (final g in games) {
    final src = _trimSlash(g.path), dest = pjoin(root, pname(src));
    if (pnorm(src).toLowerCase() == pnorm(dest).toLowerCase()) {
      continue;
    }
    final named = entryName(lib, g);
    final title = named.isEmpty ? pname(src) : named;
    job
      ..say('Moving $title to $dest')
      ..step('Moving $title ...', total == 0 ? 0 : done / total);
    String rel(String p) =>
        (p.length > src.length ? p.substring(src.length) : '').replaceAll(r'\', '/').replaceFirst(RegExp('^/+'), '');
    String rebase(String p) {
      final clean = rel(p);
      return clean.isEmpty ? dest : pjoin(dest, clean);
    }
    // a folder that was there before this copy is never removed by its failure
    final made = !fs.dirExists(dest);
    final marked = <String>[];
    final moveHostUrl = resolveReleasePageUrl(spec: g.clientSource);
    try {
      // empty folders move too
      for (final d in folders[g.id]!) {
        await breathe();
        fs.mkdirs(pjoin(dest, rel(d)));
      }
      for (final f in all[g.id]!) {
        await breathe();
        final to = pjoin(dest, rel(f));
        // 0x49: an execute bit of owner, group or others
        if (runnable != null && mode(f) & 0x49 != 0) {
          marked.add(to);
        }
        fs.mkdirs(pdir(to));
        final r = fs.openRead(f);
        if (r == null) {
          throw StateError('Could not read $f.');
        }
        LibFsWriter? w;
        try {
          w = fs.openWrite(to);
          // G5b: in parts of 1 MB, a turn for the window after each; Cancel stops inside a big file
          for (var at = 0; at < r.length; at += 1 << 20) {
            if (job.cancelled) {
              throw const DownloadRefused('Cancelled.');
            }
            final n = r.length - at < 1 << 20 ? r.length - at : 1 << 20;
            w.add(r.read(at, n));
            done += n;
            job.step('Moving $title ...', total == 0 ? 0 : done / total);
            await Future<void>.delayed(Duration.zero);
          }
        } finally {
          w?.close();
          r.close();
        }
        if (job.cancelled) {
          throw const DownloadRefused('Cancelled.');
        }
        if (fs.size(to) != fs.size(f)) {
          throw StateError('Copy check failed for $title. Nothing was deleted.');
        }
        if (_needsMotw(to)) {
          fs.markDownloaded(to, hostUrl: moveHostUrl);
        }
      }
      for (final (linkPath, linkTarget) in links[g.id]!) {
        await breathe();
        if (job.cancelled) {
          throw const DownloadRefused('Cancelled.');
        }
        final to = pjoin(dest, rel(linkPath));
        fs.mkdirs(pdir(to));
        Link(to).createSync(linkTarget);
      }
      if (marked.isNotEmpty) {
        try {
          await runnable!(marked);
        } on Object catch (e) {
          job.say('Could not mark installed programs as executable: ${plainReason(e)}', error: true);
        }
      }
    } on Object catch (e) {
      // G5a: the half copy goes, the original and its entry stay as they were
      try {
        if (made) {
          await deleteTreeAsync(fs, dest);
        }
      } on Object catch (x) {
        job.say('The half copy could not be removed: ${plainReason(x)}', error: true);
      }
      final why = plainReason(e);
      job
        ..say(why, error: true)
        ..finish(problem: why);
      return why;
    }
    for (final x in lib.entries) {
      if (x.path.isNotEmpty && _inside(x.path, src)) {
        x.path = rebase(x.path);
        if (x.exePath.isNotEmpty && _inside(x.exePath, src)) {
          x.exePath = rebase(x.exePath);
        }
        if (x.workingDirectory.isNotEmpty && _inside(x.workingDirectory, src)) {
          x.workingDirectory = rebase(x.workingDirectory);
        }
        if (x.configPath.isNotEmpty && _inside(x.configPath, src)) {
          x.configPath = rebase(x.configPath);
        }
      }
    }
    lib.save();
    // Delete the old source only after the verified copy is saved in the library, so a locked source
    // file never triggers removal of dest.
    try {
      await deleteTreeAsync(fs, src);
    } on Object catch (e) {
      job.say('Moved $title to $dest, but the old folder could not be removed completely: ${plainReason(e)}', error: true);
    }
  }
  job.finish(text: 'Done');
  return null;
}

/// Remove from library (G2, G3): an entry whose folder reHLSW made is uninstalled (asked first), every other one only
/// leaves the list.
bool uninstalls(Library lib, LibraryEntry e) => !e.manual && lib.folderDeletable(e);

/// The bytes of a small text file, bounded (problem logs, licence copies).
Uint8List utf8Bytes(String s) => Uint8List.fromList(utf8.encode(s));
