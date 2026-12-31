import 'dart:convert';

import '../common/crypto.dart';
import '../common/errors.dart';
import '../common/json_bounded.dart';
import '../common/text.dart';
import '../common/versions.dart';

/// The primary release key of update lists (base64 SubjectPublicKeyInfo, P-256).
/// Its private half is only with the maintainer (GitHub secret REHLSW_UPDATE_KEY and an offline copy), never in a repository.
const String releasePublicKey =
    'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEKny8AF7y561TbJNqmgyuWpys7hlpyiCg/c3QGCQGhrG8QHxB8Guv5x5NRJnlInhNO/UjCKt+voZAqqROvsjhYQ==';

/// Offline backup release key (base64 SubjectPublicKeyInfo, P-256).
/// Keep the backup private key strictly offline (never in GitHub secrets). If the primary key
/// or GitHub account is lost, sign an update.json with this backup key (with optional `keyId`
/// and `rotateKey` carrying a replacement primary key) so installed clients can still verify
/// and upgrade instead of being stranded.
const String releaseBackupPublicKey =
    'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEGPs/RCmRYX258PcYFYV7LArimqf5j4EM1qyPDhu9PiMlibd+eFxnHxaRqzTGhlTxfJR1UpQ3WPRDXq3oHne7Jg==';

/// Trusted P-256 public keys indexed by key id. Empty backup slots are ignored at verification time.
const Map<String, String> releaseTrustedKeys = <String, String>{
  'primary-2026': releasePublicKey,
  'backup-2026': releaseBackupPublicKey,
};

const String releaseKeyMade = '2026-12-25';
const String releaseKeyPrivateHalf = 'maintainer only (GitHub secret REHLSW_UPDATE_KEY and an offline copy), never in a repository';

/// A newer version for this system.
class UpdateInfo {
  const UpdateInfo(this.version, this.url, this.size, this.sha256, {this.list = '', this.rotateKey = ''});
  final String version, url, sha256;
  final int size;

  /// The signed list as loaded (kept for What's New, checked again when read).
  final String list;

  /// Optional signed P-256 SPKI base64 replacement key announced by a key-rotation manifest.
  final String rotateKey;

  Map<String, Object?> toJson() => {
        'version': version,
        'url': url,
        'size': size,
        'sha256': sha256,
        if (rotateKey.isNotEmpty) 'rotateKey': rotateKey,
      };
}

class UpdateNote {
  const UpdateNote(this.version, this.text);
  final String version, text;
  Map<String, Object?> toJson() => {'version': version, 'text': text};
}

/// The signed release list on GitHub (14 U1), the one place of the default source.
const String releaseListUrl = 'https://github.com/triple030/reHLSW/releases/latest/download/update.json';

/// Where lists and files may come from (14 U1, U9).
class UpdateSource {
  UpdateSource({required String updateUrl, String releaseUrl = releaseListUrl})
      : _updateUrl = updateUrl,
        _releaseUrl = releaseUrl;
  final String _updateUrl, _releaseUrl;

  static bool _https(String u) => u.length > 8 && u.toLowerCase().startsWith('https://');

  /// update.url when https and longer than 8 characters, else the release list; '' = no update look.
  String get list {
    if (_https(_updateUrl)) return _updateUrl;
    return _https(_releaseUrl) ? _releaseUrl : '';
  }

  static const Set<String> githubHosts = {'github.com', 'objects.githubusercontent.com', 'release-assets.githubusercontent.com'};

  /// https, no user part, and the host of the list source or a GitHub release host (any port, any case).
  bool hostAllowed(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.scheme.toLowerCase() != 'https' || u.userInfo.isNotEmpty || u.host.isEmpty) return false;
    final h = u.host.toLowerCase();
    final x = Uri.tryParse(list);
    if (x != null && x.host.isNotEmpty && x.host.toLowerCase() == h) return true;
    return githubHosts.contains(h);
  }
}

abstract final class UpdateList {
  static const int maxText = 64 * 1024, maxFile = 400 * 1024 * 1024, outerDepth = 4, payloadDepth = 6;
  static const int maxNotes = 30, maxNoteText = 1500, maxNotesTotal = 6000, maxNoteLines = 40;
  static final RegExp _published = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');
  static final RegExp _sha = RegExp(r'^[0-9a-f]{64}$');
  static const List<String> rids = ['win-x64', 'linux-x64', 'linux-arm64'];

  static const String tooBig = 'The update list is too big.';
  static const String notSigned = 'The update list is not signed by reHLSW.';
  static const String unknownFormat = 'The update list has an unknown format.';
  static const String noDate = 'The update list has no valid date.';
  static const String expired = 'The update list has expired.';
  static const String replay = 'The update list is older than one seen before.';
  static const String broken = 'The update list has a broken entry.';
  static const String foreignHost = 'The update file is on a host reHLSW does not load from.';

  static Map<String, String> _resolveKeys(String publicKey, Map<String, String>? trustedKeys) {
    final raw = trustedKeys ?? (publicKey == releasePublicKey ? releaseTrustedKeys : <String, String>{'default': publicKey});
    return <String, String>{
      for (final e in raw.entries)
        if (e.value.isNotEmpty) e.key: e.value,
    };
  }

  /// The payload of a list with a valid signature and schema 1 (14 U2, U3); throws [DataError] otherwise.
  /// Supports single [publicKey] or multiple named [trustedKeys] with optional envelope `keyId` and
  /// signed payload `rotateKey`.
  static Map<String, Object?> payload(String text, String publicKey, {Map<String, String>? trustedKeys}) {
    if (text.length > maxText) throw DataError(tooBig);
    final outer = jsonOrThrow(text, maxDepth: outerDepth, message: notSigned);
    if (outer is! Map || outer['payload'] is! String || outer['sig'] is! String) throw DataError(notSigned);
    final keyIdRaw = outer['keyId'];
    if (keyIdRaw != null && (keyIdRaw is! String || keyIdRaw.isEmpty)) throw DataError(notSigned);
    List<int> payload, sig;
    try {
      payload = base64.decode(outer['payload'] as String);
      sig = base64.decode(outer['sig'] as String);
    } on FormatException {
      throw DataError(notSigned);
    }
    final keys = _resolveKeys(publicKey, trustedKeys);
    var verified = false;
    if (keyIdRaw is String) {
      final exact = keys[keyIdRaw];
      if (exact != null) {
        verified = verifyP256(payload, sig, exact);
      } else if (trustedKeys == null && publicKey != releasePublicKey) {
        verified = verifyP256(payload, sig, publicKey);
      }
    } else {
      for (final k in keys.values) {
        if (verifyP256(payload, sig, k)) {
          verified = true;
          break;
        }
      }
    }
    if (!verified) throw DataError(notSigned);
    final p = jsonOrThrow(utf8Lenient(payload), maxDepth: payloadDepth, message: unknownFormat);
    if (p is! Map<String, Object?> || p['schema'] != 1) throw DataError(unknownFormat);
    final rk = p['rotateKey'];
    if (rk != null && (rk is! String || p256PublicKey(rk) == null)) throw DataError(unknownFormat);
    return p;
  }

  static const int maxUntilDays = 200;

  /// A newer version for [rid], or null. [lastPublished]: the newest signed date seen; [lastVersion]: highest
  /// manifest version seen for [lastPublished]; [published] and [onVersion] receive this list's date and version.
  /// U5: a list without a valid published date and bounded `until` timestamp is refused (the release tool always writes both).
  static UpdateInfo? read(String text, {required String current, required String rid, required String publicKey, required String lastPublished,
      String lastVersion = '', required UpdateSource source, Map<String, String>? trustedKeys, void Function(String published)? published,
      void Function(String version)? onVersion, void Function(DateTime until)? onUntil, DateTime? now}) {
    final root = payload(text, publicKey, trustedKeys: trustedKeys);
    final pb = root['published'];
    if (pb is! String || !_published.hasMatch(pb)) throw DataError(noDate);
    final pubYear = int.parse(pb.substring(0, 4));
    final pubMonth = int.parse(pb.substring(5, 7));
    final pubDay = int.parse(pb.substring(8, 10));
    final pubUtc = DateTime.utc(pubYear, pubMonth, pubDay);
    if ('${pubUtc.year.toString().padLeft(4, '0')}-${pubUtc.month.toString().padLeft(2, '0')}-${pubUtc.day.toString().padLeft(2, '0')}' != pb) {
      throw DataError(noDate);
    }
    if (pb.compareTo(lastPublished) < 0) throw DataError(replay);
    final untilRaw = root['until'];
    if (untilRaw is! String) throw DataError(noDate);
    final until = DateTime.tryParse(untilRaw);
    if (until == null) throw DataError(noDate);
    final untilUtc = until.toUtc();
    if (untilUtc.isAfter(pubUtc.add(const Duration(days: maxUntilDays)))) {
      throw DataError(noDate);
    }
    if (now != null && now.toUtc().isAfter(untilUtc.add(const Duration(minutes: 5)))) {
      throw DataError(expired);
    }
    final v = root['version'];
    final ver = Version.parse(v is String ? v : null), cur = Version.parse(current);
    if (pb == lastPublished && lastVersion.isNotEmpty) {
      final prevVer = Version.parse(lastVersion);
      if (ver != null && prevVer != null && ver < prevVer) {
        throw DataError(replay);
      }
    }
    published?.call(pb);
    if (ver != null) onVersion?.call(v! as String);
    onUntil?.call(untilUtc);
    if (ver == null || cur == null || ver <= cur) return null;
    if (!rids.contains(rid)) return null;
    final files = root['files'];
    if (files is! Map) throw DataError(broken);
    final f = files[rid];
    if (f == null) return null;
    if (f is! Map) throw DataError(broken);
    final url = f['url'], size = f['size'], sha0 = f['sha256'];
    final sha = sha0 is String ? sha0.toLowerCase() : '';
    if (url is! String || !url.toLowerCase().startsWith('https://') || size is! int || size <= 0 || size > maxFile || !_sha.hasMatch(sha)) {
      throw DataError(broken);
    }
    if (!source.hostAllowed(url)) throw DataError(foreignHost);
    final rotateKey = root['rotateKey'] is String ? root['rotateKey']! as String : '';
    return UpdateInfo(v! as String, url, size, sha, list: text, rotateKey: rotateKey);
  }

  /// Notes of every version after [from] up to [to], newest first (14 U33 to U35); a list without notes gives none; a bad list throws.
  static List<UpdateNote> notes(String text, {required String from, required String to, required String publicKey, Map<String, String>? trustedKeys}) {
    final root = payload(text, publicKey, trustedKeys: trustedKeys);
    final out = <UpdateNote>[];
    final ns = root['notes'];
    final f = Version.parse(from), t = Version.parse(to);
    if (ns is! List || f == null || t == null) return out;
    var total = 0;
    for (final n in ns.take(maxNotes)) {
      if (n is! Map || n['version'] is! String || n['text'] is! String) continue;
      final v = n['version'] as String;
      final pv = Version.parse(v);
      if (pv == null || pv <= f || pv > t || out.any((x) => x.version == v)) continue;
      final room = maxNotesTotal - total;
      final text = plainText(n['text'] as String, room < maxNoteText ? room : maxNoteText, maxLines: maxNoteLines);
      if (text.isEmpty) continue;
      total += text.length;
      out.add(UpdateNote(v, text));
      if (total >= maxNotesTotal) break;
    }
    out.sort((a, b) => Version.parse(b.version)!.compareTo(Version.parse(a.version)!));
    return out;
  }
}
