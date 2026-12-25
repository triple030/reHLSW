/// Client manifests of the downloader (08-library G24 to G28, G44, G46): download specs, the loader checks, the load order.
library;

import 'dart:convert';

import '../catalog/fields.dart';
import '../catalog/yaml.dart';
import 'game_data.dart';

/// Hosts other than GitHub a manifest may download from (https only, each file with its checksum) (G27).
const List<String> directHosts = [
  'www.etlegacy.com', 'mirror.etlegacy.com', 'archive.org', 'files.ioquake3.org', 'download.tuxfamily.org', 'warsow.net', 'cdn.openttd.org', 'deponie.yamagi.org', 'dl.xonotic.org',
  'zandronum.com', // the Zandronum client, pinned SHA-256
  // the official downloads of free standalone games, each pinned
  'www.smokin-guns.org', 'ddnet.org', 'mirror2.urbanterror.info', 'downloads.sourceforge.net',
  'playmorepromode.com', // CNQ3 and CPMA of the CPMA team, each pinned
  'q3defrag.org', // DeFRaG of its makers, pinned
  'raw.githubusercontent.com', // pinned OldUnreal Linux installer scripts (SHA-256 required)
];

/// Pages a manifest may link (only opened, never downloaded from).
const List<String> pageHosts = [
  'github.com', 'www.moddb.com', 'ioquake3.org', 'www.ioquake3.org', 'store.steampowered.com', 'www.oldunreal.com', 'legal.epicgames.com',
  'www.openttd.org', 'xonotic.org', 'www.yamagi.org', 'openarena.ws',
  'assault.cubers.net', 'www.redeclipse.net', 'unvanquished.net', 'sourceforge.net', 'www.urbanterror.info',
  'www.openmohaa.org', 'www.gog.com',
];

const int maxManifestBytes = 64 * 1024;
const int maxClientsPerFile = 12, maxItems = 40, maxOnly = 20, maxNotes = 3;

final RegExp fetchSpecRx = RegExp(
    r'^github:([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})/([A-Za-z0-9._\-+*]{1,120})(?:@([A-Za-z0-9._\-+]{1,60}))?(?:#([0-9a-f]{64}))?$');
final RegExp directSpecRx = RegExp(r'^url:(https://[A-Za-z0-9.\-]{3,80}/[A-Za-z0-9._\-/+%?=&]{1,200})#([0-9a-f]{64})$');
final RegExp _latestUrlRx = RegExp(r'^https://github\.com/([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})/releases/latest/download/([A-Za-z0-9._\-+*]{1,120})$');
final RegExp _pinnedUrlRx =
    RegExp(r'^https://github\.com/([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})/releases/download/([A-Za-z0-9._\-+]{1,60})/([A-Za-z0-9._\-+*]{1,120})$');
final RegExp githubDownloadRx =
    RegExp(r'^https://github\.com/([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})/releases/download/([A-Za-z0-9._\-+]{1,60})/([A-Za-z0-9._\-+]{1,120})$');

/// The host of an https address, lower case; null when not https.
String? httpsHost(String url) {
  final u = Uri.tryParse(url);
  return u == null || u.scheme != 'https' || u.host.isEmpty ? null : u.host.toLowerCase();
}

bool allowedDirect(String url) => directHosts.contains(httpsHost(url));

/// 08 G61: an own client file's download from any https host, pinned by its SHA-256 (never md5).
final RegExp ownSpecRx = RegExp(r'^own:(https://[A-Za-z0-9.\-]{3,80}/[A-Za-z0-9._\-/+%?=&]{1,200})#([0-9a-f]{64})$');

/// A host an own download may name: a name with a letter top level part, never an address or localhost.
bool ownHostOk(String? host) =>
    host != null && RegExp(r'^[a-z0-9](?:[a-z0-9\-]{0,62}\.)+[a-z][a-z\-]{1,62}$').hasMatch(host) && !host.endsWith('.localhost');

/// The address and pin of a direct (`url:`) or own (`own:`) spec; null for a GitHub spec.
(String, String)? directParts(String spec) {
  final d = directSpecRx.firstMatch(spec) ?? ownSpecRx.firstMatch(spec);
  return d == null ? null : (d.group(1)!, d.group(2)!);
}

bool validFetchSpec(String? s) {
  if (s == null) return false;
  if (fetchSpecRx.hasMatch(s)) return true;
  final o = ownSpecRx.firstMatch(s);
  if (o != null) return ownHostOk(httpsHost(o.group(1)!));
  final m = directSpecRx.firstMatch(s);
  return m != null && allowedDirect(m.group(1)!);
}

/// The spec of a manifest url (G27, G46): latest as github:O/R/FILE, pinned with @TAG, an allowed host only with its SHA-256 checksum; null = not allowed.
/// [own] (G61): any other https host with its [sha256] gives `own:URL#SHA`. MD5 is never accepted as a verification pin.
String? fetchSpecFromUrl(String url, {String sha256 = '', String md5 = '', bool own = false}) {
  final pin = sha256.length == 64 ? sha256 : '';
  final m = _latestUrlRx.firstMatch(url);
  if (m != null) return 'github:${m.group(1)}/${m.group(2)}/${m.group(3)}${pin.isNotEmpty ? '#$pin' : ''}';
  if (pin.isNotEmpty && allowedDirect(url) && directSpecRx.hasMatch('url:$url#$pin')) return 'url:$url#$pin';
  final p = _pinnedUrlRx.firstMatch(url);
  if (p != null) return 'github:${p.group(1)}/${p.group(2)}/${p.group(4)}@${p.group(3)}${pin.isNotEmpty ? '#$pin' : ''}';
  if (own && sha256.length == 64 && ownHostOk(httpsHost(url)) && ownSpecRx.hasMatch('own:$url#$sha256')) return 'own:$url#$sha256';
  return null;
}

/// github:owner/repo/... -> github:owner/repo; url:https://host/... -> url:host (two specs of one origin are versions of one client, G39).
String specOrigin(String spec) {
  if (spec.startsWith('github:')) {
    final p = spec.substring(7).split('/');
    return p.length >= 2 ? 'github:${p[0].toLowerCase()}/${p[1].toLowerCase()}' : spec;
  }
  if (spec.startsWith('url:') || spec.startsWith('own:')) {
    final h = Uri.tryParse(spec.substring(4).split('#')[0]);
    if (h != null && h.host.isNotEmpty) return '${spec.substring(0, 4)}${h.host.toLowerCase()}';
  }
  return spec;
}

/// The host a spec downloads from (for the progress window).
String specHost(String spec) {
  final d = directParts(spec);
  return d == null ? 'github.com' : (httpsHost(d.$1) ?? 'github.com');
}

/// The project or directory page of a spec (never the raw executable/archive file itself).
String? specPage(String spec) {
  final m = fetchSpecRx.firstMatch(spec);
  if (m != null) {
    return 'https://github.com/${m.group(1)}/${m.group(2)}';
  }
  final raw = directParts(spec)?.$1;
  if (raw == null) return null;
  final u = Uri.tryParse(raw);
  if (u == null || u.scheme != 'https' || u.host.isEmpty) return null;
  final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
  final dir = segs.length > 1 ? '/${segs.sublist(0, segs.length - 1).join('/')}/' : '/';
  return 'https://${u.host.toLowerCase()}$dir';
}

final RegExp _datedTagRx = RegExp(r'-\d{4}-\d{2}(?:-\d{2})?$');

/// A tag that moves (continuous, nightly, latest, latest-build): refused for static manifests.
bool rollingTag(String tag) =>
    !_datedTagRx.hasMatch(tag) &&
    RegExp(r'^(continuous|nightly|latest|devbuild|dev|snapshot)(?:$|[_\-\.])', caseSensitive: false).hasMatch(tag);

class ManifestError implements Exception {
  const ManifestError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One download of a manifest (G25 to G28).
class ClientItem {
  ClientItem({
    required this.name,
    this.url = '',
    this.spec = '',
    this.fallbackUrl = '',
    this.fallbackSpec = '',
    this.fallbackGhSha = false,
    this.required = false,
    this.isDefault = false,
    this.group = '',
    this.only = const [],
    this.flatten = false,
    this.page,
    this.copy = false,
    this.manual = false,
    this.keepAs = '',
    this.installer = false,
    this.noBox = false,
    this.eula,
    this.eulaName = '',
    this.eulaStart = '',
    this.eulaEnd = '',
    this.strip = 0,
    this.into = '',
    this.ghSha = false,
    this.inner = '',
    this.allowLibraries = false,
  });
  final String name, url, spec, fallbackUrl, fallbackSpec, group, keepAs, eulaName, eulaStart, eulaEnd, into;

  /// A zip inside this archive that is unpacked in its place (G33e): Unvanquished keeps its engine as windows-amd64.zip.
  final String inner;
  final bool required, isDefault, flatten, copy, manual, installer, noBox, ghSha, fallbackGhSha, allowLibraries;
  final List<String> only;
  final String? page, eula;
  final int strip;

  bool get hasFallback => fallbackSpec.isNotEmpty;
}

/// One client of a manifest file.
class ClientManifest {
  String game = '', name = '', file = '';
  String options = '', title = '', launch = '', connect = '', exe = '', about = '', info = '', installerKind = 'nsis', headingStyle = '';
  String presetFile = '', fallbackFile = '', fallbackUnless = '', presetPrefix = '';
  bool openFolder = false, available = true, official = false, isDefault = false, servers = false, supported = true, startInInstall = false, windowsFallback = false;
  int order = 0, steamApp = 0;
  List<String> games = const [], iwads = const [], notes = const [];
  final List<ClientItem> items = [];
  final Map<String, String> preset = {};
  GameDataSpec? gameData;

  ClientItem? get client {
    for (final i in items) {
      if (i.required) return i;
    }
    return null;
  }

  Iterable<ClientItem> get extras => items.where((i) => !i.required);
  Iterable<ClientItem> get downloadable => items.where((i) => !i.manual);
  String get source => client?.spec ?? '';
  String get fallbackSource => client?.fallbackSpec ?? '';
  String get storePage => 'https://store.steampowered.com/app/$steamApp/';
}

final RegExp _keyRx = RegExp(r'^[A-Za-z0-9_\-]{1,30}$'), _cvarRx = RegExp(r'^[A-Za-z0-9_]{1,40}$');
final RegExp _valRx = RegExp(r'^[A-Za-z0-9_.\-^~` ]{1,60}$'), _pathRx = RegExp(r'^[A-Za-z0-9_.\-/]{1,120}$');
final RegExp _optRx = RegExp(r'^-[A-Za-z0-9._\- ]{1,100}$');
final RegExp _linkRx = RegExp(r'\[([^\[\]]{1,80})\]\(([^()\s]{1,300})\)');
const List<String> headingStyles = ['caps-colon', 'caps', 'plain', 'plain-colon'];

/// A text as shown (links without their target).
String plainLinks(String s) => s.replaceAllMapped(_linkRx, (m) => m.group(1)!);

String _s(YMap m, String k) {
  final v = m.get(k);
  return v is YScalar ? v.value : '';
}

bool _yes(String s) => s == 'yes' || s == 'true';
String _clip(String s) => s.length > 90 ? s.substring(0, 90) : s;

String? _pageOk(String p) {
  final h = httpsHost(p);
  return p.isNotEmpty && h != null && (pageHosts.contains(h) || directHosts.contains(h)) ? p : null;
}

String _intoOk(String s) => s.isEmpty
    ? ''
    : RegExp(r'^[A-Za-z0-9_.\-/]{1,60}/$').hasMatch(s) && !s.contains('..') && !s.startsWith('/') ? s : throw const ManifestError('into is not a folder path.');

/// A program name, or a path of up to 3 plain folders inside the install folder (G26, G34b: bin/amd64/redeclipse.exe).
bool _exeOk(String exe, String os) {
  final parts = exe.split('/');
  if (parts.length > 4) return false;
  for (final p in parts.take(parts.length - 1)) {
    if (!RegExp(r'^[A-Za-z0-9_\-][A-Za-z0-9._\-]{0,39}$').hasMatch(p) || p.replaceAll('.', '').isEmpty) return false;
  }
  return RegExp(os == 'windows' ? r'^[A-Za-z0-9._\-]{1,60}\.exe$' : r'^[A-Za-z0-9._\-]{1,60}$').hasMatch(parts.last) && parts.last.replaceAll('.', '').isNotEmpty;
}

String _innerOk(String s) => s.isEmpty || RegExp(r'^[A-Za-z0-9_\-][A-Za-z0-9._\-]{0,59}\.zip$').hasMatch(s) ? s : throw const ManifestError('inner is not a zip name.');

String _keepAs(String s) => RegExp(r'^[A-Za-z0-9._\-]{1,60}$').hasMatch(s) ? s : '';

bool _unsupportedArchiveUrl(String url) {
  final u = Uri.tryParse(url);
  final path = (u?.path ?? url).toLowerCase();
  return path.endsWith('.7z') || path.endsWith('.rar') || path.endsWith('.tar.zst');
}

String _osText(YMap root, String key, String os) {
  final n = root.get('$key-$os');
  return n is YScalar ? n.value : _s(root, key);
}

List<String> _notes(YMap root, String os) {
  final n = root.get('notes-$os') ?? root.get('notes');
  if (n is! YList) return const [];
  return [
    for (final x in n.items.whereType<YScalar>())
      if (plainLinks(x.value.length > 400 ? x.value.substring(0, 400) : x.value).length <= 90) x.value.length > 400 ? x.value.substring(0, 400) : x.value
  ].take(maxNotes).toList();
}

/// The checks of the loader for a manifest text on Windows and Linux (G26, the admin editor uses them too): null = usable, else the reason.
String? checkManifest(String text, String file) {
  if (utf8.encode(text).length > maxManifestBytes) return 'The manifest is larger than 64 KB.';
  for (final os in const ['windows', 'linux']) {
    try {
      if (parseManifests(text, file, os).isEmpty) return 'No client in the file.';
    } on YamlError catch (e) {
      return 'line ${e.line}: ${e.detail}';
    } on ManifestError catch (e) {
      return e.message;
    }
  }
  return null;
}

/// Fields an own client file (G61) may not carry: nothing of it starts a program but the client, nothing claims to be official.
const Set<String> ownForbidden = {
  'installer', 'installer-linux', 'installer-kind', 'installer-kind-linux', 'manual', 'manual-windows', 'manual-linux',
  'eula', 'eula-linux', 'eula-name', 'eula-name-linux', 'eula-start', 'eula-start-linux', 'eula-end', 'eula-end-linux',
  'preset', 'preset-file', 'preset-file-linux',
  'preset-fallback-file', 'preset-fallback-unless', 'preset-prefix', 'options', 'launch', 'iwads', 'steam', 'official', 'connect', 'copy',
  'copy-linux', 'as', 'as-linux', 'libs', 'libs-linux', 'steam-app', 'steam-depots', 'steam-depots-linux', 'size-mb', 'size-mb-linux', 'verify-file',
};

void _ownCheck(YNode n, int depth) {
  if (depth > 4) return;
  if (n is YMap) {
    for (final e in n.items) {
      if (ownForbidden.contains(e.key)) throw ManifestError('"${e.key}" is not allowed in an own client file.');
      _ownCheck(e.value, depth + 1);
    }
  } else if (n is YList) {
    for (final x in n.items) {
      _ownCheck(x, depth + 1);
    }
  }
}

/// The clients of a manifest file for a system (windows, linux, macos); throws [ManifestError] or [YamlError].
/// [own]: an own client file of a new name (G61): any https host with its SHA-256, the fields of [ownForbidden] refused.
List<ClientManifest> parseManifests(String text, String file, String os, {bool own = false}) {
  if (utf8.encode(text).length > maxManifestBytes) throw const ManifestError('The manifest is larger than 64 KB.');
  final root = Yaml.parse(text, file);
  if (root is! YMap) throw const ManifestError('Not a map.');
  if (own) _ownCheck(root, 0);
  final cl = root.get('clients');
  if (cl is! YList) {
    final one = _one(root, os, own)..file = file;
    if (one.supported && one.windowsFallback) _tagProtonInfo(one);
    return [one];
  }
  if (cl.items.length > maxClientsPerFile) throw const ManifestError('Too many clients.');
  final res = <ClientManifest>[];
  for (final c in cl.items.whereType<YMap>()) {
    final merged = YMap(c.line, c.col);
    for (final it in root.items) {
      if (it.key != 'clients' && it.key != 'extras') merged.items.add(it);
    }
    for (final it in c.items) {
      if (it.key == 'game-data' || it.key == 'game_data') {
        final prev = merged.get('game-data') ?? merged.get('game_data');
        merged.items.removeWhere((x) => x.key == 'game-data' || x.key == 'game_data');
        if (prev is YMap && it.value is YMap) {
          merged.items.add(YEntry('game-data', it.keyLine, it.keyCol, mergeGameDataMaps(prev, it.value as YMap)));
        } else {
          merged.items.add(it);
        }
        continue;
      }
      merged.items.removeWhere((x) => x.key == it.key);
      merged.items.add(it);
    }
    final all = YList(c.line, c.col);
    final mine = c.get('items'), shared = root.get('extras');
    if (mine is YList) all.items.addAll(mine.items);
    if (shared is YList) all.items.addAll(shared.items);
    merged.items.removeWhere((x) => x.key == 'items');
    merged.items.add(YEntry('items', 0, 0, all));
    res.add(_one(merged, os, own)..file = file);
  }
  if (os == 'linux') {
    final nativeLinux = [for (final m in res) if (m.supported && m.steamApp == 0 && !m.windowsFallback) m];
    if (nativeLinux.isNotEmpty) {
      final nativeNames = {for (final m in nativeLinux) m.name.toLowerCase()};
      for (final m in res) {
        if (!m.supported || !m.windowsFallback) continue;
        // Native Linux builds supersede duplicate Windows entries and Windows installers in the same manifest.
        if (nativeNames.contains(m.name.toLowerCase()) || (m.client?.installer ?? false)) {
          m.supported = false;
          m.windowsFallback = false;
          m.exe = '';
          m.items.removeWhere((i) => i.required);
        }
      }
    }
  }
  for (final m in res) {
    if (m.supported && m.windowsFallback) _tagProtonInfo(m);
  }
  return res;
}

void _tagProtonInfo(ClientManifest m) {
  const tag = ' (Proton/Wine)';
  if (m.info.isEmpty) {
    m.info = 'Windows client (Proton/Wine)';
  } else if (!m.info.toLowerCase().contains('proton') && !m.info.toLowerCase().contains('wine')) {
    final base = m.info.length + tag.length > 90 ? m.info.substring(0, 90 - tag.length) : m.info;
    m.info = '$base$tag';
  }
}

ClientManifest _one(YMap root, String os, bool own) {
  final m = ClientManifest()
    ..game = _s(root, 'game')
    ..name = _s(root, 'name');
  final ord = int.tryParse(_s(root, 'order'));
  if (ord != null) m.order = ord.clamp(0, 99);
  m.games = [for (final g in m.game.split(',')) if (g.trim().isNotEmpty) GameKeys.norm(g.trim())];
  if (m.games.isEmpty || m.games.any((g) => !_keyRx.hasMatch(g))) throw const ManifestError('game is not valid.');
  m.about = _clip(plainLinks(_osText(root, 'about', os)));
  m.info = _clip(plainLinks(_osText(root, 'info', os)));
  m.headingStyle = _s(root, 'heading-style');
  if (m.headingStyle.isNotEmpty && !headingStyles.contains(m.headingStyle)) throw const ManifestError('heading-style is not valid.');
  m.isDefault = _yes(_s(root, 'default'));
  m.official = _yes(_s(root, 'official'));
  m.available = !(_s(root, 'available') == 'no' || _s(root, 'available') == 'false');
  m.openFolder = _yes(_s(root, 'open-folder'));
  m.title = _clip(_s(root, 'title'));
  m.options = _s(root, 'options');
  if (m.options.isNotEmpty && !_optRx.hasMatch(m.options)) throw const ManifestError('options is not valid.');
  m.launch = _s(root, 'launch');
  if (m.launch.isNotEmpty && !_optRx.hasMatch(m.launch)) throw const ManifestError('launch is not valid.');
  m.servers = _yes(_s(root, 'servers'));
  m.iwads = _s(root, 'iwads').split(' ').where((x) => RegExp(r'^[A-Za-z0-9._\-]{1,40}\.wad$').hasMatch(x)).take(12).toList();
  m.connect = _s(root, 'connect');
  if (m.connect.isNotEmpty && (!RegExp(r'^[-+A-Za-z0-9_ <>]{1,128}$').hasMatch(m.connect) || !m.connect.contains('<ADDRPORT>'))) {
    throw const ManifestError('connect is not valid.');
  }
  final sa = _s(root, 'steam');
  if (sa.isNotEmpty) {
    final n = int.tryParse(sa);
    if (n == null || n < 1 || n > 99999999) throw const ManifestError('steam is not an app number.');
    m.steamApp = n;
    m.notes = _notes(root, os);
    return m;
  }
  final items = root.get('items');
  var hasLinuxRequiredUrl = false;
  var hasWinRequiredUrl = false;
  if (items is YList) {
    for (final n in items.items.whereType<YMap>()) {
      if (_yes(_s(n, 'required'))) {
        if (_s(n, 'url-linux').isNotEmpty) hasLinuxRequiredUrl = true;
        if (_s(n, 'url').isNotEmpty) hasWinRequiredUrl = true;
      }
    }
  }
  final useWinFallback = os == 'linux' && _s(root, 'exe-linux').isEmpty && !hasLinuxRequiredUrl && hasWinRequiredUrl;
  final effOs = useWinFallback ? 'windows' : os;
  m.windowsFallback = useWinFallback;
  final rawInstallerKind = effOs != 'windows' && _s(root, 'installer-kind-$effOs').isNotEmpty
      ? _s(root, 'installer-kind-$effOs')
      : _s(root, 'installer-kind');
  m.installerKind = switch (rawInstallerKind) {
    'inno' => 'inno',
    'linux-sh' => 'linux-sh',
    _ => 'nsis',
  };
  m.exe = effOs == 'windows' ? _s(root, 'exe') : _s(root, 'exe-$effOs');
  if (m.exe.isNotEmpty && !_exeOk(m.exe, effOs)) {
    throw const ManifestError('exe is not a file name.');
  }
  final si = _s(root, 'start-in');
  if (si.isNotEmpty && si != 'install') throw const ManifestError('start-in is install.');
  m.startInInstall = si == 'install';
  m.notes = _notes(root, os);
  m.presetFile = effOs != 'windows' && _s(root, 'preset-file-$effOs').isNotEmpty ? _s(root, 'preset-file-$effOs') : _s(root, 'preset-file');
  m.presetPrefix = _s(root, 'preset-prefix');
  if (m.presetPrefix != '' && m.presetPrefix != 'seta' && m.presetPrefix != 'set') throw const ManifestError('preset-prefix is seta or set.');
  m.fallbackFile = _s(root, 'preset-fallback-file');
  m.fallbackUnless = _s(root, 'preset-fallback-unless');
  for (final p in [m.presetFile, m.fallbackFile, m.fallbackUnless]) {
    if (p.isNotEmpty && (!_pathRx.hasMatch(p) || p.contains('..') || p.startsWith('/'))) throw const ManifestError('A preset path is not valid.');
  }
  if (items is YList) {
    if (items.items.length > maxItems) throw const ManifestError('Too many items.');
    for (final n in items.items.whereType<YMap>()) {
      final perOs = n.items.any((x) => x.key.startsWith('url-'));
      final sfx = effOs == 'windows' ? '' : '-$effOs';
      final isManual = _yes(_s(n, 'manual-$effOs')) || _yes(_s(n, 'manual'));
      if (_s(n, 'steam-app').isNotEmpty) {
        throw const ManifestError('steam-app item downloads are not supported.');
      }
      final String url;
      if (perOs) {
        url = effOs == 'windows' ? _s(n, 'url') : _s(n, 'url$sfx');
      } else {
        url = effOs != 'windows' && (_yes(_s(n, 'required')) || _yes(_s(n, 'installer'))) ? '' : _s(n, 'url');
      }
      String o(String k) => sfx.isNotEmpty && _s(n, '$k$sfx').isNotEmpty ? _s(n, '$k$sfx') : _s(n, k);
      if (url.isEmpty && !isManual) {
        if (_yes(_s(n, 'required'))) m.supported = false;
        continue;
      }
      if (isManual) {
        final pg = _pageOk(_s(n, 'page'));
        if (pg == null) throw const ManifestError('A manual item needs a page on an allowed host.');
        m.items.add(ClientItem(
          name: _clip(_s(n, 'name')),
          group: _clip(_s(n, 'group')),
          page: pg,
          required: _yes(_s(n, 'required')),
          manual: true,
          noBox: !(_s(n, 'tickbox') == 'yes' || _s(n, 'tickbox') == 'true'),
        ));
        continue;
      }
      if (_yes(o('installer'))) {
        throw const ManifestError('installer: yes is not supported. Use a portable archive or manual: yes.');
      }
      if (_unsupportedArchiveUrl(url)) {
        throw ManifestError('The url uses an unsupported archive format: $url');
      }
      if (_latestUrlRx.hasMatch(url)) {
        throw const ManifestError('Unpinned /releases/latest/download/ urls are not allowed. Pin a release tag and SHA-256.');
      }
      final pinnedMatch = _pinnedUrlRx.firstMatch(url);
      if (pinnedMatch != null && rollingTag(pinnedMatch.group(3)!)) {
        throw ManifestError('Rolling release tag "${pinnedMatch.group(3)!}" is not allowed. Pin an immutable tag and SHA-256.');
      }
      final sha = o('sha256').toLowerCase();
      if (sha == 'github') {
        throw const ManifestError('sha256: github is not allowed. Provide a literal 64-hex SHA-256.');
      }
      if (sha.isNotEmpty && !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) throw const ManifestError('sha256 is not valid.');
      final md5 = o('md5').toLowerCase();
      if (md5.isNotEmpty && !RegExp(r'^[0-9a-f]{32}$').hasMatch(md5)) throw const ManifestError('md5 is not valid.');
      if (sha.isEmpty && md5.isNotEmpty) throw const ManifestError('MD5 alone is not accepted. Provide sha256.');
      final spec = fetchSpecFromUrl(url, sha256: sha, own: own);
      if (spec == null && own && httpsHost(url) != null) throw ManifestError('A download from ${httpsHost(url)} needs its SHA-256.');
      if (spec == null) throw ManifestError('The url is not a GitHub release download: $url');
      if (sha.isEmpty) throw const ManifestError('Every download needs a literal 64-hex SHA-256.');

      final hasOsFallback = sfx.isNotEmpty && _s(n, 'fallback-url$sfx').isNotEmpty;
      final String fallbackUrl;
      final String rawFallbackSha;
      if (effOs == 'windows') {
        fallbackUrl = _s(n, 'fallback-url');
        rawFallbackSha = _s(n, 'fallback-sha256');
      } else if (hasOsFallback) {
        fallbackUrl = _s(n, 'fallback-url$sfx');
        rawFallbackSha = _s(n, 'fallback-sha256$sfx');
      } else if (perOs || _yes(_s(n, 'required')) || _yes(_s(n, 'installer'))) {
        fallbackUrl = '';
        rawFallbackSha = _s(n, 'fallback-sha256$sfx');
      } else {
        fallbackUrl = _s(n, 'fallback-url');
        rawFallbackSha = _s(n, 'fallback-sha256');
      }
      var fallbackSpec = '';
      if (fallbackUrl.isNotEmpty) {
        if (_unsupportedArchiveUrl(fallbackUrl)) {
          throw ManifestError('The fallback-url uses an unsupported archive format: $fallbackUrl');
        }
        if (_latestUrlRx.hasMatch(fallbackUrl)) {
          throw const ManifestError('Unpinned /releases/latest/download/ fallback-url is not allowed. Pin a release tag and SHA-256.');
        }
        final fbPinnedMatch = _pinnedUrlRx.firstMatch(fallbackUrl);
        if (fbPinnedMatch != null && rollingTag(fbPinnedMatch.group(3)!)) {
          throw ManifestError('Rolling release tag "${fbPinnedMatch.group(3)!}" is not allowed on fallback-url.');
        }
        final fbSha = rawFallbackSha.toLowerCase();
        if (fbSha == 'github') {
          throw const ManifestError('fallback-sha256: github is not allowed. Provide a literal 64-hex SHA-256.');
        }
        if (fbSha.isNotEmpty && !RegExp(r'^[0-9a-f]{64}$').hasMatch(fbSha)) {
          throw const ManifestError('fallback-sha256 is not valid.');
        }
        final resolvedFbSpec = fetchSpecFromUrl(fallbackUrl, sha256: fbSha, own: own);
        if (resolvedFbSpec == null && fbSha.isEmpty && (own || allowedDirect(fallbackUrl)) && httpsHost(fallbackUrl) != null) {
          throw ManifestError('A fallback download from ${httpsHost(fallbackUrl)} needs its SHA-256.');
        }
        if (resolvedFbSpec == null) {
          throw ManifestError('The fallback-url is not an allowed download: $fallbackUrl');
        }
        if (fbSha.isEmpty) {
          throw const ManifestError('Every fallback download needs a literal 64-hex SHA-256.');
        }
        fallbackSpec = resolvedFbSpec;
      } else if (rawFallbackSha.isNotEmpty) {
        throw const ManifestError('fallback-sha256 requires fallback-url.');
      }

      final onl = sfx.isNotEmpty ? (n.get('only$sfx') ?? n.get('only')) : n.get('only');
      final only = onl is YList ? [for (final x in onl.items.whereType<YScalar>()) x.value] : <String>[];
      if (only.length > maxOnly || only.any((x) => !_pathRx.hasMatch(x) || x.contains('..'))) throw const ManifestError('An only path is not valid.');
      m.items.add(ClientItem(
        name: _clip(_s(n, 'name')),
        url: url,
        spec: spec,
        fallbackUrl: fallbackUrl,
        fallbackSpec: fallbackSpec,
        required: _yes(_s(n, 'required')),
        isDefault: _yes(_s(n, 'default')),
        group: _clip(_s(n, 'group')),
        only: only,
        flatten: _yes(o('flatten')),
        page: _pageOk(_s(n, 'page')),
        copy: _yes(o('copy')),
        keepAs: _keepAs(o('as')),
        noBox: _s(n, 'tickbox') == 'no' || _s(n, 'tickbox') == 'false',
        eula: _pageOk(o('eula')),
        eulaName: _clip(o('eula-name')),
        eulaStart: _clip(o('eula-start')),
        eulaEnd: _clip(o('eula-end')),
        strip: (int.tryParse(o('strip')) ?? 0).clamp(0, 3),
        into: _intoOk(o('into')),
        inner: _innerOk(o('inner')),
        allowLibraries: _yes(o('libs')),
      ));
    }
  }
  if (!m.supported) return m;
  if (m.items.where((i) => i.required).length != 1) throw const ManifestError('Exactly one item must have required: yes (the client).');
  final pr = root.get('preset');
  if (pr is YMap) {
    for (final e in pr.items.take(40)) {
      final v = e.value;
      if (_cvarRx.hasMatch(e.key) && v is YScalar && _valRx.hasMatch(v.value)) m.preset[e.key] = v.value;
    }
  }
  final gd = root.get('game-data') ?? root.get('game_data');
  if (gd != null) {
    if (gd is! YMap) throw const ManifestError('game-data must be a map.');
    m.gameData = parseGameDataSpec(gd, effOs);
  }
  return m;
}

/// Where the manifests come from (G24): shipped, the user's own folder.
abstract class ManifestSource {
  /// File names of the shipped manifests.
  List<String> shippedNames();
  String? shipped(String name);

  /// The user's own file of that name (data folder, gamedownloader), null when none or over 64 KB.
  String? own(String name);
}

/// All clients for a system (G24, G61): shipped manifests are read-only and never overridden by same-name user files.
/// User-defined games load only from `own-*.yml` with [ownForbidden] enforced.
/// [problems] gets "file: reason" of every skipped attempt.
List<ClientManifest> loadManifests(ManifestSource src, String os, {List<String>? problems, List<String> ownNames = const []}) {
  final out = _loadShipped(src, os, problems);
  // G61: own client files of new names (`own-*.yml`), after the shipped ones, with the own rules
  final shipped = {for (final n in src.shippedNames()) n.toLowerCase()};
  final seen = <String>{};
  for (final name in ownNames.where(isOwnManifestName).take(200)) {
    if (shipped.contains(name.toLowerCase()) || !seen.add(name.toLowerCase())) continue;
    final t = src.own(name);
    if (t == null) continue;
    try {
      final l = parseManifests(t, name, os, own: true);
      // an own file is the client of the game its name says, of no other (otherwise `own-x.yml` with
      // `game: quake3` could offer an untrusted download as a client of a shipped game)
      final key = name.substring(4, name.length - 4);
      if (l.any((m) => m.games.length != 1 || m.games.single != key)) throw ManifestError('An own client file serves its own game only ($key).');
      out.addAll(l);
    } on Object catch (e) {
      problems?.add('$name: $e');
    }
  }
  return out;
}

/// The name of an own client file (G61): `own-` and a game key, `.yml`.
bool isOwnManifestName(String n) => RegExp(r'^own-[a-z0-9][a-z0-9_]{0,15}\.yml$').hasMatch(n);

List<ClientManifest> _loadShipped(ManifestSource src, String os, List<String>? problems) {
  final names = <String>{...src.shippedNames().where((n) => n.toLowerCase().endsWith('.yml'))};
  final sorted = names.toList()..sort();
  final out = <ClientManifest>[];
  for (final name in sorted) {
    final text = src.shipped(name);
    if (text == null) continue;
    try {
      out.addAll(parseManifests(text, name, os));
    } on Object catch (e) {
      problems?.add('$name: $e');
    }
  }
  return out;
}

/// The clients offered for a game: supported here, by order, then name.
List<ClientManifest> clientsFor(List<ClientManifest> all, String gameKey) {
  final k = GameKeys.norm(gameKey);
  return [for (final m in all) if (m.supported && m.games.contains(k)) m]
    ..sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// The first client of a game with a download (not a Steam one).
ClientManifest? clientFor(List<ClientManifest> all, String gameKey) {
  for (final m in clientsFor(all, gameKey)) {
    if (m.steamApp == 0) return m;
  }
  return null;
}

/// The games an entry starts (07 J13): its own game, and every game of the client manifest it was installed from
/// ([clientName] of a client serving [gameKey]; Odamex installed for Doom also serves Doom II and Odamex).
Set<String> servedGames(String gameKey, String clientName, List<ClientManifest> all) {
  final k = GameKeys.norm(gameKey);
  final out = <String>{gameKey};
  if (clientName.isEmpty) return out;
  for (final m in all) {
    if (m.name == clientName && m.games.contains(k)) out.addAll(m.games);
  }
  return out;
}
