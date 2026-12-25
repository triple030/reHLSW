/// Release facts of free clients (08-library G30) and their updates (G37 to G39): the GitHub API asked once per repository per
/// 5 minutes, kept on disk (a pinned tag for good, the newest after 1 hour with ETag, an old copy at most 30 days), direct hosts by HEAD.
library;

import 'dart:async';
import 'dart:convert';

import '../common/json_bounded.dart';
import '../common/plain_failure.dart';
import 'library_download.dart';
import 'library_fs.dart';
import 'library_manifests.dart';

const int maxReleaseJson = 4000000;
const int releaseMemoryMs = 5 * 60 * 1000, releaseFreshMs = 60 * 60 * 1000, releaseStaleMs = 30 * 24 * 60 * 60 * 1000;

/// True when [spec] resolves via direct HTTP HEAD/Range without calling `api.github.com`:
/// direct `url:` / `own:` specs, or pinned `github:owner/repo/file@tag#checksum` specs without wildcards.
bool isDirectPinnedSpec(String spec) {
  if (directSpecRx.hasMatch(spec) || ownSpecRx.hasMatch(spec)) return true;
  final m = fetchSpecRx.firstMatch(spec);
  if (m == null) return false;
  final name = m.group(3)!, pinTag = m.group(4) ?? '', pinSha = m.group(5) ?? '';
  return pinTag.isNotEmpty && !name.contains('*') && pinSha.length == 64;
}

class ReleaseResolver {
  ReleaseResolver(this.transport, this.fs, this.cacheDir, {required this.nowMs});
  final DownloadTransport transport;
  final LibFs fs;
  final String cacheDir;
  final int Function() nowMs;
  final Map<String, (int, String)> _mem = {};
  final Map<String, Future<String>> _inFlight = {};
  final Map<String, (int, ReleaseAsset)> _directMem = {};
  final Map<String, Future<ReleaseAsset>> _directInFlight = {};
  int _rateLimitedUntilMs = 0;

  static final RegExp _fileNameRx = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._\-+]{0,119}$');

  /// True when [spec] can be resolved without a network call to `api.github.com`
  /// (direct/pinned spec or fresh in-memory/disk release cache).
  bool hasFreshCache(String spec) {
    if (isDirectPinnedSpec(spec)) return true;
    final m = fetchSpecRx.firstMatch(spec);
    if (m == null) return false;
    final owner = m.group(1)!, repo = m.group(2)!, pinTag = m.group(4) ?? '';
    final key = '$owner/$repo@$pinTag';
    final now = nowMs();
    final hit = _mem[key];
    if (hit != null && now - hit.$1 < releaseMemoryMs) return true;
    final fixed = pinTag.isNotEmpty && !rollingTag(pinTag);
    final raw = fs.read(_cacheFile(owner, repo, pinTag), max: maxReleaseJson * 2);
    if (raw == null) return false;
    try {
      final c = boundedJson(utf8.decode(raw), maxChars: maxReleaseJson * 2, maxDepth: 2);
      if (c is Map && c['at'] is int && c['body'] is String) {
        final age = now - (c['at'] as int);
        return fixed || age < releaseFreshMs;
      }
    } on Object {
      // broken cache file
    }
    return false;
  }

  /// The asset a spec names; throws [DownloadRefused] with the reason.
  Future<ReleaseAsset> resolve(String spec) async {
    final dm = directSpecRx.firstMatch(spec);
    if (dm != null && allowedDirect(dm.group(1)!)) return _direct(dm.group(1)!, dm.group(2)!);
    // G61: an own client file's https address, pinned by its SHA-256
    final om = ownSpecRx.firstMatch(spec);
    if (om != null && ownHostOk(httpsHost(om.group(1)!))) return _direct(om.group(1)!, om.group(2)!, own: true);
    final m = fetchSpecRx.firstMatch(spec);
    if (m == null) throw const DownloadRefused('Not a valid fetch entry.');
    final owner = m.group(1)!, repo = m.group(2)!, name = m.group(3)!;
    final pinTag = m.group(4) ?? '', pinSha = m.group(5) ?? '';
    if (pinTag.isNotEmpty && !name.contains('*') && pinSha.length == 64) {
      return _directPinnedGithub(owner, repo, pinTag, name, pinSha);
    }
    final txt = await _releaseJson(owner, repo, pinTag);
    final o = boundedJson(txt, maxChars: maxReleaseJson, maxDepth: 8);
    if (o is! Map) throw const DownloadRefused('GitHub answered something else.');
    final tag = o['tag_name'] is String ? o['tag_name'] as String : '';
    final pub = o['published_at'] is String && (o['published_at'] as String).length >= 10 ? (o['published_at'] as String).substring(0, 10) : '';
    final page = 'https://github.com/$owner/$repo/releases/tag/${Uri.encodeComponent(tag)}';
    // a star is any run of name characters, matched without a regex (40 stars would otherwise cause
    // catastrophic backtracking over a long asset name)
    final assets = o['assets'] is List ? (o['assets'] as List).whereType<Map<dynamic, dynamic>>().take(2000).toList() : const <Map<dynamic, dynamic>>[];
    final hits = [for (final a in assets) if (a['name'] is String && assetNameMatches(name, a['name'] as String)) a];
    if (hits.length > 1) throw DownloadRefused('$name matches ${hits.length} files of the release $tag.');
    if (hits.isEmpty) throw DownloadRefused('The release $tag has no file $name.', kind: DownloadFailureKind.remoteUnavailable);
    final a = hits.first;
    final url = a['browser_download_url'] is String ? a['browser_download_url'] as String : '';
    final h = httpsHost(url);
    if (h == null || (h != 'github.com' && !h.endsWith('.githubusercontent.com'))) throw const DownloadRefused('The release names an address outside GitHub.');
    final dg = a['digest'] is String ? a['digest'] as String : '';
    var sha = RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(dg) ? dg.substring(7).toLowerCase() : '';
    if (sha.isNotEmpty && pinSha.length == 64 && sha != pinSha) {
      throw const DownloadRefused('The checksum of the release differs from the one in the manifest.', kind: DownloadFailureKind.checksumMismatch);
    }
    if (sha.isEmpty && pinSha.length == 64) sha = pinSha;
    final size = a['size'] is int ? a['size'] as int : -1;
    if (size < 0) throw const DownloadRefused('The release names no size.');
    return ReleaseAsset(url: url, size: size, sha256: sha, release: tag, name: a['name'] as String, published: pub, page: page);
  }

  static final RegExp _tagRx = RegExp(r'^[A-Za-z0-9._\-+]{1,60}$');
  static final RegExp _releaseLinkRx =
      RegExp(r'^https://github\.com/([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})(?:/releases(?:/(?:tag/([A-Za-z0-9._\-+%]{1,60})|latest))?/?)?$');

  /// 08 G55: the zip, tar and tar.gz files of a GitHub release link (`/releases/tag/TAG`, `/releases/latest`, the
  /// repository): asked as [resolve] asks (cache, rate limit), at most 50, each with its download address and size.
  Future<List<ReleaseAsset>> listAssets(String link) async {
    final m = _releaseLinkRx.firstMatch(link.trim());
    if (m == null) throw const DownloadRefused('This is not a GitHub release link.');
    final owner = m.group(1)!, repo = m.group(2)!;
    // the tag names the cache file and the request: decoded it must contain only safe tag characters
    // (otherwise `%2e%2e%2f` could leave the cache folder, and a broken `%` would throw)
    String tag;
    try {
      tag = Uri.decodeComponent(m.group(3) ?? '');
    } on Object {
      throw const DownloadRefused('This is not a GitHub release link.');
    }
    if (tag.isNotEmpty && !_tagRx.hasMatch(tag)) throw const DownloadRefused('This is not a GitHub release link.');
    final o = boundedJson(await _releaseJson(owner, repo, tag), maxChars: maxReleaseJson, maxDepth: 8);
    if (o is! Map) throw const DownloadRefused('GitHub answered something else.');
    final rel = o['tag_name'] is String ? o['tag_name'] as String : '';
    final out = <ReleaseAsset>[];
    for (final a in (o['assets'] is List ? o['assets'] as List : const <Object?>[]).whereType<Map<dynamic, dynamic>>().take(2000)) {
      final name = a['name'] is String ? a['name'] as String : '';
      final url = a['browser_download_url'] is String ? a['browser_download_url'] as String : '';
      final size = a['size'] is int ? a['size'] as int : -1;
      final l = name.toLowerCase();
      if (!_fileNameRx.hasMatch(name) || !(l.endsWith('.zip') || l.endsWith('.tar') || l.endsWith('.tar.gz') || l.endsWith('.tgz'))) continue;
      if (!githubDownloadRx.hasMatch(url) || size < 0 || size > maxDownloadBytes) continue;
      final dg = a['digest'] is String ? a['digest'] as String : '';
      out.add(ReleaseAsset(
          url: url,
          size: size,
          sha256: RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(dg) ? dg.substring(7).toLowerCase() : '',
          release: rel,
          name: name));
      if (out.length >= 50) break;
    }
    return out;
  }

  static final RegExp _contentRangeRx = RegExp(r'^bytes\s+\d+-\d+/(\d+)$', caseSensitive: false);

  Future<ReleaseAsset> _direct(String url, String pin, {bool own = false}) async {
    final dl = Downloader(transport);
    var r = await dl.open(url, head: true);
    if (r == null) throw DownloadRefused('${httpsHost(url)} does not answer.', kind: DownloadFailureKind.remoteUnavailable);
    r.cancel?.call();
    int? size = r.status >= 200 && r.status < 300 ? r.length : null;
    // Some CDNs (e.g. cdn.openttd.org) reject HEAD with 405 Method Not Allowed: fall back to a 1-byte Range GET.
    if (r.status == 405 || r.status == 501 || (r.status >= 200 && r.status < 300 && size == null)) {
      final rg = await dl.open(url, headers: const {'range': 'bytes=0-0'});
      if (rg == null) throw DownloadRefused('${httpsHost(url)} does not answer.', kind: DownloadFailureKind.remoteUnavailable);
      rg.cancel?.call();
      r = rg;
      if (rg.status == 206) {
        final cr = _contentRangeRx.firstMatch((rg.headers['content-range'] ?? '').trim());
        size = cr == null ? null : int.tryParse(cr.group(1)!);
      } else if (rg.status >= 200 && rg.status < 300) {
        size = rg.length;
      }
    }
    if (r.status < 200 || r.status >= 300) {
      throw DownloadRefused(
        '${httpsHost(url)} answered ${r.status}.',
        kind: isRemoteUnavailableStatus(r.status) ? DownloadFailureKind.remoteUnavailable : DownloadFailureKind.other,
      );
    }
    if (size == null) throw const DownloadRefused('The host does not tell the size of the file.');
    var fname = RegExp(r'filename="?([^";]+)"?').firstMatch(r.headers['content-disposition'] ?? '')?.group(1) ?? url.substring(url.lastIndexOf('/') + 1);
    if (!_fileNameRx.hasMatch(fname) || fname.contains('..')) fname = 'download.zip';
    final ver = RegExp(r'\d+(?:\.\d+)+').firstMatch(fname);
    return ReleaseAsset(
        url: url,
        size: size,
        sha256: pin.length == 64 ? pin : '',
        release: ver == null ? '' : 'v${ver.group(0)}',
        name: fname,
        page: specPage('${own ? 'own' : 'url'}:$url#$pin') ?? 'https://${httpsHost(url)}/');
  }

  Future<ReleaseAsset> _directPinnedGithub(String owner, String repo, String pinTag, String name, String pinSha) {
    final key = '$owner/$repo@$pinTag/$name#$pinSha';
    final now = nowMs();
    final hit = _directMem[key];
    if (hit != null && now - hit.$1 < releaseMemoryMs) return Future<ReleaseAsset>.value(hit.$2);
    final pending = _directInFlight[key];
    if (pending != null) return pending;
    final directUrl = 'https://github.com/$owner/$repo/releases/download/${Uri.encodeComponent(pinTag)}/${Uri.encodeComponent(name)}';
    final pageUrl = 'https://github.com/$owner/$repo/releases/tag/${Uri.encodeComponent(pinTag)}';
    late final Future<ReleaseAsset> fut;
    fut = _direct(directUrl, pinSha).then((base) {
      final asset = ReleaseAsset(
        url: directUrl,
        size: base.size,
        sha256: pinSha.length == 64 ? pinSha : '',
        release: pinTag,
        name: name,
        page: pageUrl,
      );
      _directMem[key] = (nowMs(), asset);
      return asset;
    }).whenComplete(() {
      if (identical(_directInFlight[key], fut)) _directInFlight.remove(key);
    });
    _directInFlight[key] = fut;
    return fut;
  }

  String _cacheFile(String owner, String repo, String tag) => pjoin(cacheDir, '${owner}_${repo}_${tag.isNotEmpty ? tag : 'latest'}.json');

  static String _rateLimitMessage(int untilMs, int now) {
    final min = ((untilMs - now) / 60000).ceil();
    return 'The request limit of GitHub is used up (resets in about ${min < 1 ? 1 : min} min).';
  }

  Future<String> _releaseJson(String owner, String repo, String pinTag) {
    final key = '$owner/$repo@$pinTag';
    final now = nowMs();
    final hit = _mem[key];
    if (hit != null && now - hit.$1 < releaseMemoryMs) return Future<String>.value(hit.$2);
    final pending = _inFlight[key];
    if (pending != null) return pending;
    late final Future<String> fut;
    fut = _fetchReleaseJson(owner, repo, pinTag, key, now).whenComplete(() {
      if (identical(_inFlight[key], fut)) _inFlight.remove(key);
    });
    _inFlight[key] = fut;
    return fut;
  }

  Future<String> _fetchReleaseJson(String owner, String repo, String pinTag, String key, int now) async {
    final file = _cacheFile(owner, repo, pinTag);
    final fixed = pinTag.isNotEmpty && !rollingTag(pinTag);
    String? stale, anyStale, etag;
    final raw = fs.read(file, max: maxReleaseJson * 2);
    if (raw != null) {
      try {
        final c = boundedJson(utf8.decode(raw), maxChars: maxReleaseJson * 2, maxDepth: 2);
        if (c is Map && c['at'] is int && c['body'] is String) {
          final age = now - (c['at'] as int);
          anyStale = c['body'] as String;
          etag = c['etag'] is String ? c['etag'] as String : null;
          if (fixed || age < releaseStaleMs) {
            stale = anyStale;
            if (fixed || age < releaseFreshMs) {
              _mem[key] = (now, stale);
              return stale;
            }
          }
        }
      } on Object {
        // a broken cache file is asked again
      }
    }
    if (_rateLimitedUntilMs > now) {
      if (anyStale != null) {
        _mem[key] = (now, anyStale);
        return anyStale;
      }
      throw DownloadRefused(
        _rateLimitMessage(_rateLimitedUntilMs, now),
        kind: DownloadFailureKind.remoteUnavailable,
      );
    }
    var url = pinTag.isNotEmpty
        ? 'https://api.github.com/repos/$owner/$repo/releases/tags/${Uri.encodeComponent(pinTag)}'
        : 'https://api.github.com/repos/$owner/$repo/releases/latest';
    final hdrs = {
      'accept': 'application/vnd.github+json',
      if (anyStale != null && etag != null && etag.length < 200 && !RegExp(r'[\x00-\x1f]').hasMatch(etag)) 'if-none-match': etag,
    };
    var unreachable = false;
    try {
      DownloadResponse? r;
      for (var hop = 0; hop <= 3; hop++) {
        r = await transport.get(url, headers: hdrs);
        if (r == null) {
          unreachable = true;
          throw const DownloadRefused('GitHub does not answer.', kind: DownloadFailureKind.remoteUnavailable);
        }
        if (r.status == 301 || r.status == 302 || r.status == 303 || r.status == 307 || r.status == 308) {
          final loc = r.headers['location'];
          r.cancel?.call();
          if (loc == null || loc.isEmpty || hop == 3) {
            throw DownloadRefused('GitHub answered ${r.status}.');
          }
          final Uri? next;
          try {
            next = Uri.tryParse(url)?.resolve(loc);
          } on FormatException {
            throw const DownloadRefused('GitHub sent an invalid redirect.');
          }
          if (next == null || next.scheme != 'https' || next.host.toLowerCase() != 'api.github.com') {
            throw const DownloadRefused('GitHub redirected outside api.github.com.');
          }
          url = next.toString();
          continue;
        }
        break;
      }
      if (r == null) {
        unreachable = true;
        throw const DownloadRefused('GitHub does not answer.', kind: DownloadFailureKind.remoteUnavailable);
      }
      if (r.status == 304 && anyStale != null) {
        r.cancel?.call();
        _store(file, anyStale, r.headers['etag'] ?? etag);
        _mem[key] = (now, anyStale);
        return anyStale;
      }
      if (r.status != 200) {
        r.cancel?.call();
        final remaining = r.headers['x-ratelimit-remaining']?.trim();
        final resetEpochSec = int.tryParse((r.headers['x-ratelimit-reset'] ?? '').trim());
        final retryAfterSec = int.tryParse((r.headers['retry-after'] ?? '').trim());
        final isRateLimited = r.status == 429 || (r.status == 403 && (remaining == '0' || resetEpochSec != null || retryAfterSec != null));
        if (isRateLimited) {
          int untilMs;
          if (resetEpochSec != null) {
            untilMs = resetEpochSec * 1000;
          } else if (retryAfterSec != null && retryAfterSec > 0) {
            untilMs = now + retryAfterSec * 1000;
          } else {
            untilMs = now + 60 * 1000;
          }
          const maxCooldownMs = 2 * 60 * 60 * 1000;
          final cooldownUntil = untilMs <= now ? now + 60 * 1000 : (untilMs - now > maxCooldownMs ? now + maxCooldownMs : untilMs);
          if (cooldownUntil > _rateLimitedUntilMs) _rateLimitedUntilMs = cooldownUntil;
          if (anyStale != null) {
            _mem[key] = (now, anyStale);
            return anyStale;
          }
          throw DownloadRefused(
            _rateLimitMessage(untilMs, now),
            kind: DownloadFailureKind.remoteUnavailable,
          );
        }
        throw DownloadRefused(
          'GitHub answered ${r.status}.',
          kind: isRemoteUnavailableStatus(r.status) ? DownloadFailureKind.remoteUnavailable : DownloadFailureKind.other,
        );
      }
      final body = utf8.decode(await Downloader.readAll(r, maxReleaseJson), allowMalformed: true);
      _store(file, body, r.headers['etag']);
      _mem[key] = (now, body);
      return body;
    } on Object catch (e) {
      final fallbackBody = stale ?? (unreachable || isNetworkUnavailableFailure(e) ? anyStale : null);
      if (fallbackBody != null) {
        _mem[key] = (now, fallbackBody);
        return fallbackBody;
      }
      rethrow;
    }
  }

  void _store(String file, String body, String? etag) {
    try {
      fs.mkdirs(cacheDir);
      fs.writeAtomic(file, utf8.encode(jsonEncode({'at': nowMs(), 'etag': etag, 'body': body})));
    } on Object {
      // no cache
    }
  }
}

final RegExp _assetNameRx = RegExp(r'^[A-Za-z0-9._\-+]*$');

/// Does the asset [name] match [pattern] (a file name of a fetch entry, `*` = any run of the name characters
/// `A-Z a-z 0-9 . _ - +`)? Linear: the parts between the stars are found from the left, the last one at the end.
bool assetNameMatches(String pattern, String name) {
  // pattern and stars hold name characters only, so the whole name does
  if (name.length > 255 || !_assetNameRx.hasMatch(name)) return false;
  final parts = pattern.split('*');
  if (parts.length == 1) return pattern == name;
  if (!name.startsWith(parts.first) || !name.endsWith(parts.last) || name.length < parts.first.length + parts.last.length) return false;
  var at = parts.first.length;
  final end = name.length - parts.last.length;
  for (final p in parts.sublist(1, parts.length - 1)) {
    final i = p.isEmpty ? at : name.indexOf(p, at);
    if (i < 0 || i + p.length > end) return false;
    at = i + p.length;
  }
  return true;
}

/// A newer client found for an entry.
class ClientOffer {
  const ClientOffer(this.spec, this.asset);
  final String spec;
  final ReleaseAsset asset;
}

/// Is a newer client offered (G38, G39)? [resolve] asks the release facts (40 s each, the caller's bound).
Future<ClientOffer?> clientOfferFor(String installed, String release, String installedSha, List<String> shipped, Future<ReleaseAsset> Function(String spec) resolve) async {
  if (installed.isEmpty) return null;
  final pinned = installed.startsWith('url:') || installed.contains('@');
  if (!pinned) {
    final a = await resolve(installed);
    final sha = a.sha256;
    final newer = sha.isNotEmpty && installedSha.isNotEmpty ? sha.toLowerCase() != installedSha.toLowerCase() : a.release.isNotEmpty && a.release != release;
    return newer ? ClientOffer(installed, a) : null;
  }
  final same = <String>{for (final s in shipped) if (s != installed && specOrigin(s) == specOrigin(installed)) s}.toList();
  if (same.length != 1) return null;
  return ClientOffer(same.first, await resolve(same.first));
}

/// One installed client to look at.
class ClientCheck {
  const ClientCheck(this.id, this.source, this.release, this.sha, this.shipped);
  final String id, source, release, sha;
  final List<String> shipped;
}

/// The schedule of client update looks (G37): at most once an hour unless forced, 3 at a time, 40 s each; never throws.
class ClientUpdates {
  ClientUpdates({required this.nowMs, required this.resolve, this.parallel = 3, this.lookupMs = 40000, this.everyMs = 60 * 60 * 1000});
  final int Function() nowMs;
  final Future<ReleaseAsset> Function(String spec) resolve;
  final int parallel, lookupMs, everyMs;
  final Map<String, ClientOffer> found = {};
  int? _last;
  bool _running = false;
  int maxRunning = 0;

  /// Looks at the entries; false when skipped (too soon or running).
  Future<bool> check(List<ClientCheck> entries, {bool force = false}) async {
    final now = nowMs();
    if (_running || !force && _last != null && now - _last! < everyMs) return false;
    _running = true;
    _last = now;
    try {
      final queue = [...entries.where((e) => e.source.isNotEmpty)];
      var active = 0;
      Future<void> worker() async {
        while (queue.isNotEmpty) {
          final e = queue.removeAt(0);
          active++;
          if (active > maxRunning) maxRunning = active;
          try {
            final o = await clientOfferFor(e.source, e.release, e.sha, e.shipped, resolve).timeout(Duration(milliseconds: lookupMs));
            if (o != null) {
              found[e.id] = o;
            } else {
              found.remove(e.id);
            }
          } on Object {
            // a failed look keeps what was known
          } finally {
            active--;
          }
        }
      }

      await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
    } finally {
      _running = false;
    }
    return true;
  }
}
