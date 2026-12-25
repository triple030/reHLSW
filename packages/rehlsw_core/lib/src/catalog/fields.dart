/// Keys and the checked fields of a game (01-game-catalog keys, validation).
library;

import 'yaml.dart';

abstract final class GameKeys {
  /// Older keys of saved profiles and user files, read as today's keys.
  static const Map<String, String> renamed = {
    'hl': 'halflife_steam', 'hlw': 'halflife_won', 'cs2': 'counterstrike2', 'csgo': 'counterstrike_go',
    'css': 'cs_source', 'dods': 'dod_source', 'hl2dm': 'halflife2dm', 'l4d2': 'left4dead2',
    'tf2': 'teamfortress2', 'd3': 'doom3', 'qw': 'quakeworld', 'q2': 'quake2', 'q3': 'quake3',
    'q4': 'quake4', 'etqw': 'quakewars', 'bf1942': 'battlefield1942', 'bf2': 'battlefield2',
    'gs_stella': 'battlefield2142', 'gs_bfvietnam': 'bfvietnam', 'valve_hl': 'halflife_steam',
    'valve_hlw': 'halflife_won', 'xash_hl': 'halflife_xash3d', 'valve_hl2dm': 'halflife2dm',
    'valve_cs2': 'counterstrike2', 'valve_csgo': 'counterstrike_go', 'valve_css': 'cs_source',
    'valve_dods': 'dod_source', 'valve_tf2': 'teamfortress2', 'valve_l4d2': 'left4dead2',
    'id_doom': 'doom', 'id_doom2': 'doom2', 'id_d3': 'doom3', 'id_qw': 'quakeworld', 'id_q2': 'quake2',
    'id_q3': 'quake3', 'id_q4': 'quake4', 'id_quakelive': 'quakelive', 'id_etqw': 'quakewars',
    'q3_cod': 'callofduty', 'q3_cod2': 'callofduty2', 'q3_cod4': 'callofduty4', 'q3_coduo': 'callofduty_uo',
    'q3_codww': 'callofduty_waw', 'q3_iw5': 'callofduty_mw3', 'q3_et': 'wolfenstein_et', 'q3_rtcw': 'rtcw',
    'wolfenstein_rtcw': 'rtcw', 'wolf09': 'wolfenstein09', 'q3_jk2': 'jediknight2', 'q3_jk3': 'jediacademy',
    'q3_ef': 'eliteforce', 'q3_ef2': 'eliteforce2', 'q3_sof2': 'soldierfortune2', 'q3_urt': 'urbanterror',
    'q3_nexuiz': 'nexuiz', 'q3_tremulous': 'tremulous', 'ea_bf1942': 'battlefield1942',
    'ea_bf2': 'battlefield2', 'ea_bf2142': 'battlefield2142', 'ea_bfvietnam': 'bfvietnam',
    'gs_arma2pc': 'arma2', 'gs_armedass': 'armedassault', 'gs_armygame': 'americasarmy', 'gs_avp2': 'avp2',
    'gs_ccrenegade': 'renegade', 'gs_crysis': 'crysis', 'gs_crysiswars': 'crysiswars',
    'gs_devastation': 'devastation', 'gs_dh2004': 'deerhunter04', 'gs_dh2005': 'deerhunter05',
    'gs_fear': 'fear', 'gs_gore': 'gore', 'gs_halo': 'halo', 'gs_jbnightfire': 'nightfire',
    'gs_kingpin': 'kingpin', 'gs_lotd': 'landofdead', 'gs_moha': 'moh_airborne', 'gs_mohaa': 'moh_allied',
    'gs_mohpa': 'moh_pacific', 'gs_nfs6': 'nfs_hotpursuit2', 'gs_opflash': 'opflashpoint',
    'gs_painkiller': 'painkiller', 'gs_pariahpc': 'pariah', 'gs_postal2': 'postal2',
    'gs_projectigi2': 'projectigi2', 'gs_rmth2003': 'trophyhunter03', 'gs_rune': 'rune',
    'gs_serioussamse': 'serioussam', 'gs_stalker': 'stalker', 'gs_swat4': 'swat4',
    'gs_swbfront2ps2': 'battlefront2', 'gs_swbfrontpc': 'battlefront', 'gs_swrcommando': 'republiccommando',
    'gs_terminator3': 'terminator3', 'gs_tribesv': 'tribesvengeance', 'gs_unreal': 'unreal',
    'gs_unreal2': 'unreal2', 'gs_ut2': 'ut2003', 'gs_ut3': 'ut3', 'gs_vietcong': 'vietcong',
    'gs_vietcong2': 'vietcong2', '7dtd': '7daystodie', 'ark': 'ark_evolved', 'bg2': 'battlegrounds2',
    'conan': 'conanexiles', 'dst': 'dontstarve', 'fof': 'fistfulfrags', 'forest': 'theforest',
    'sotf': 'sonsoftheforest', 'gmod': 'garrysmod', 'hidden': 'thehidden', 'hll': 'hellletloose',
    'kf': 'killingfloor', 'kf2': 'killingfloor2', 'mcjava': 'minecraft', 'mcbe': 'minecraft_be',
    'mta': 'multitheftauto', 'ns2': 'natselection2', 'nwn': 'neverwinter', 'nwn2': 'neverwinter2',
    'nwnee': 'neverwinter_ee', 'pvkii': 'piratesvikings', 'ro': 'redorchestra', 'rs2': 'risingstorm2',
    'spaceeng': 'spaceengineers', 'zomboid': 'projectzomboid', 'zps': 'zombiepanic',
  };

  /// Today's key of a key: a key with ":" becomes lower case with "_", then the rename table.
  static String norm(String? k) {
    var s = k ?? '';
    if (s.contains(':')) s = s.replaceAll(':', '_').toLowerCase();
    return renamed[s] ?? s;
  }

  static final RegExp _newRx = RegExp(r'^[a-z0-9][a-z0-9_]{0,15}$');

  /// A key for a new game: lower case word up to 16, not an old key.
  static bool validNew(String? k) => k != null && !k.contains('\n') && _newRx.hasMatch(k) && !renamed.containsKey(k);
}

abstract final class HeadingNames {
  static const List<String> names = ['caps-colon', 'caps', 'plain', 'plain-colon'];
  static const String fallback = 'caps-colon';
  static bool valid(String s) => names.contains(s);
}

abstract final class PasswordModes {
  static const List<String> names = [
    'none',
    'plus',
    'plusAfter',
    'set',
    'dashEquals',
    'dashAfter',
    'doubleDashAfter',
    'urlQuery',
    'serverPassword',
    'positional',
  ];
  static bool valid(String s) => names.contains(s);
}

abstract final class ConnectPorts {
  static const List<String> names = ['game', 'query'];
  static bool valid(String s) => names.contains(s);
}

/// "config:" programs: a path below the game folder, no "..", no drive, ends .exe.
abstract final class GameConfigProgram {
  static final RegExp _rx =
      RegExp(r'^[A-Za-z0-9 _()\-.]{1,60}([\\/][A-Za-z0-9 _()\-.]{1,60}){0,3}$');
  static bool valid(String? rel) {
    if (rel == null || rel.length > 120 || rel.contains('\n') || !_rx.hasMatch(rel)) return false;
    if (!rel.toLowerCase().endsWith('.exe')) return false;
    for (final seg in rel.split(RegExp(r'[\\/]'))) {
      if (seg.trim().isEmpty) return false;
      if (seg.replaceAll('.', '').isEmpty) return false;
    }
    return true;
  }
}

/// "fetch:" sources: github:OWNER/REPO/ASSET[@TAG][#SHA] or url:https://ALLOWED/...#SHA.
abstract final class FetchSpec {
  static final RegExp specRx = RegExp(
      r'^github:([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})/([A-Za-z0-9._\-+*]{1,120})(?:@([A-Za-z0-9._\-+]{1,60}))?(?:#([0-9a-f]{64}|[0-9a-f]{32}))?$');
  static const List<String> directHosts = [
    'www.etlegacy.com', 'archive.org', 'files.ioquake3.org', 'download.tuxfamily.org', 'warsow.net',
    'cdn.openttd.org', 'deponie.yamagi.org', 'dl.xonotic.org',
  ];
  static final RegExp directRx =
      RegExp(r'^url:(https://[A-Za-z0-9.\-]{3,80}/[A-Za-z0-9._\-/+%?=&]{1,200})#([0-9a-f]{64}|[0-9a-f]{32})$');

  static bool allowedDirect(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.scheme != 'https') return false;
    final h = u.host.toLowerCase();
    return directHosts.any((x) => x.toLowerCase() == h);
  }

  static bool isValid(String? spec) {
    if (spec == null || spec.contains('\n')) return false;
    if (specRx.hasMatch(spec)) return true;
    final d = directRx.firstMatch(spec);
    return d != null && allowedDirect(d.group(1)!);
  }
}

/// The redistributable names of data/redist/redist.yml (only entries that pass their checks).
abstract final class RedistKeys {
  static final RegExp keyRx = RegExp(r'^[a-z0-9]{1,16}$');
  static final RegExp _hex = RegExp(r'^[0-9a-f]{64}$');
  static final RegExp _file = RegExp(r'^[A-Za-z0-9_.\-]{1,60}$');
  static const List<String> _hosts = ['download.microsoft.com', 'www.openal.org'];

  static bool validKey(String? k) => k != null && !k.contains('\n') && keyRx.hasMatch(k);

  /// Keys in file order; a broken file gives none.
  static List<String> read(String? text) {
    final out = <String>[];
    if (text == null) return out;
    YNode root;
    try {
      root = Yaml.parse(text, 'redist.yml');
    } on YamlError {
      return out;
    }
    if (root is! YMap) return out;
    for (final it in root.items) {
      final v = it.value;
      if (v is YMap && _ok(it.key, v)) out.add(it.key);
    }
    return out;
  }

  static bool _ok(String key, YMap m) {
    String s(String k) {
      final n = m.get(k);
      return n is YScalar ? n.value.trim() : '';
    }

    int n(String k) => int.tryParse(s(k)) ?? 0;
    final name = s('name'), signer = s('signer'), url = s('url');
    final sha = s('sha256').toLowerCase(), zipFile = s('zip-file'), zipSha = s('zip-sha256').toLowerCase();
    final unpack = s('unpack'), page = s('page');
    final check = s('check').split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    final u = Uri.tryParse(url);
    const maxSize = 200 << 20;
    return validKey(key) &&
        name.isNotEmpty &&
        name.length <= 60 &&
        signer.isNotEmpty &&
        signer.length <= 80 &&
        check.isNotEmpty &&
        u != null &&
        u.isAbsolute &&
        u.scheme == 'https' &&
        _hosts.contains(u.host.toLowerCase()) &&
        _hex.hasMatch(sha) &&
        n('size') > 0 &&
        n('size') <= maxSize &&
        (zipFile.isEmpty ||
            (_file.hasMatch(zipFile) && _hex.hasMatch(zipSha) && n('zip-size') > 0 && n('zip-size') <= maxSize)) &&
        (unpack.isEmpty || _file.hasMatch(unpack)) &&
        (page.isEmpty || page.startsWith('https://'));
  }
}
