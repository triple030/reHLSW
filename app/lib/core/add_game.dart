// Add a game, one way in (08 G50 to G62): the steps and everything they decide, without widgets. The window draws it;
// the tests drive it. Files go only into the data folder; nothing of an imported file runs or downloads here.
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';

import 'found_server.dart';
import 'library.dart';
import 'new_game.dart';

export 'found_server.dart';

/// The steps (08 G50): program, name and icon, servers, joining, more and the summary; the import preview.
enum AddStep { program, name, servers, join, more, import }

/// A join form of step 4 (G54): its label and arguments with `<ADDRPORT>`, `<HOST>`, `<PORT>`.
typedef JoinForm = ({String label, List<String> args});

const List<JoinForm> joinForms = [
  (label: '+connect <ADDRPORT>', args: ['+connect', '<ADDRPORT>']),
  (label: '-connect <ADDRPORT>', args: ['-connect', '<ADDRPORT>']),
  (label: '<ADDRPORT>', args: ['<ADDRPORT>']),
  (label: '-join <ADDRPORT>', args: ['-join', '<ADDRPORT>']),
  (label: 'Other', args: []),
];

/// The password forms of step 4 (G54).
const List<JoinForm> passwordForms = [
  (label: 'None', args: []),
  (label: '+password X', args: ['+password', '<PASSWORD>']),
  (label: '+set password X', args: ['+set', 'password', '<PASSWORD>']),
  (label: '?password=X', args: ['?password=<PASSWORD>']),
  (label: '-p X', args: ['-p', '<PASSWORD>']),
  (label: 'Own', args: []),
];

const int _bare = 2, _otherJoin = 4, _urlPw = 3, _ownPw = 5;

/// The two pictures of an icon (32 and 16 px PNG).
typedef IconPair = ({Uint8List px32, Uint8List px16});

/// What the flow needs of the program; tests give fakes.
class AddGameSys {
  AddGameSys({
    required this.lib,
    LibFs? fs,
    required this.dataDir,
    required this.shippedKeys,
    this.gamesDir,
    this.ask,
    this.decode,
    this.reload,
    this.releaseAssets,
    this.exeIcon,
    this.windows = true,
  }) : fs = fs ?? lib.fs;

  /// The icon of a program (08 G19c's reader `peIconOf`; the app reads it off the UI thread); null: read here.
  final Future<ProgramIcon?> Function(String exe)? exeIcon;

  final AppLibrary lib;

  /// The data folder's files (games_user.yml, gamedownloader, icons).
  final LibFs fs;
  final String dataDir;

  /// Where the catalog reads games_user.yml (the data folder; portable: not the `user` folder of [dataDir]).
  final String? gamesDir;

  /// Keys of the shipped games: never written, never "own".
  final Set<String> shippedKeys;

  /// Find (G53, 02 rule 80a): every answer of the one address; null: no network (tests without one).
  final Future<List<(ServerRecord, String)>> Function(String host, int port)? ask;

  /// A picture to the two icon PNGs (the engine decodes; tests fake it); null when it cannot be read.
  final Future<IconPair?> Function(Uint8List bytes)? decode;

  /// The game files read again at once (01 rule 11c).
  final void Function()? reload;

  /// The files of a GitHub release link (G55).
  final Future<List<ReleaseAsset>> Function(String link)? releaseAssets;
  final bool windows;

  Catalog get catalog => lib.catalog;
  String get gamesUser => pjoin(gamesDir ?? dataDir, 'games_user.yml');
  String get clientDir => pjoin(dataDir, 'gamedownloader');
  String get iconDir => lib.iconDir;
  Set<String> get families => {for (final f in Families().every) f.name};

  /// G57: a key with a block in games_user.yml that no shipped file has.
  bool isOwn(String key) {
    if (shippedKeys.contains(key)) {
      return false;
    }
    final t = _read(gamesUser, 4 << 20);
    if (t == null) {
      return false;
    }
    try {
      final r = Yaml.parse(t, 'games_user.yml');
      final g = r is YMap ? r.get('games') : null;
      return g is YMap && g.items.any((e) => e.key == key);
    } on YamlError {
      return false;
    }
  }

  String? _read(String path, int max) {
    final b = fs.read(path, max: max);
    return b == null ? null : utf8.decode(b, allowMalformed: true);
  }
}

/// What the program wires into Add a game and the removal of an own game (set in main).
abstract final class AddGameHooks {
  static Future<List<(ServerRecord, String)>> Function(String host, int port)? ask;
  static void Function()? reload;
  static Set<String> Function()? shippedKeys;

  /// The folder the catalog reads games_user.yml from.
  static String? gamesDir;

  /// The picture of a game key as the Games window and the game picker show it (08 G51c, 05 L14e); null: the
  /// catalog's shipped pictures only.
  static String Function(String gameKey)? iconOf;
}

/// The state of the Add a game window.
class AddGameFlow {
  AddGameFlow(this.sys);
  final AddGameSys sys;

  AddStep step = AddStep.program;

  /// Edit game... of own game [editKey] (G57); null: a new game.
  String? editKey;

  /// Notes shown under the step (errors, "Asking ...").
  String note = '';

  String exe = '';
  GameDef? recognized;
  List<GameDef> ties = const [];

  /// The known game picked from the preset list (G51).
  GameDef? preset;

  String name = '';
  IconPair? icon;

  String address = '';
  bool asking = false;
  List<FoundServer> found = const [];
  int picked = 0;
  bool skipServers = false;
  FoundServer? get server => skipServers || found.isEmpty ? null : found[picked.clamp(0, found.length - 1)];

  int joinForm = 0;
  String otherJoin = '';
  int passwordForm = 0;
  String ownPassword = '';
  bool skipJoin = false;

  bool advanced = false;
  int family = 1; // index of newGameFamilies
  int masterType = 0;
  String masters = '', extra = '', extra2 = '';
  String lanPorts = '';
  String launchOptions = '';
  QueryTemplateDef? template;
  String downloadLink = '';
  List<ReleaseAsset> assets = const [];
  int asset = 0;
  String downloadSha = '';
  String downloadExe = '';
  OwnClient? keptClient;

  ShareRead? imported;
  IconPair? importedIcon;

  /// The new game of the last Add (key), and the library entry it made (id).
  String addedKey = '', addedId = '';

  /// G51: a dropped or picked file: a game file goes to the import, a program is recognised.
  Future<void> takeFile(String path) async {
    note = '';
    final p = path.trim();
    if (p.toLowerCase().endsWith('.rehlsw-game.yml')) {
      await importFile(p);
      return;
    }
    setExe(p);
  }

  void setExe(String path) {
    exe = path.trim();
    note = '';
    recognized = null;
    ties = const [];
    if (exe.isEmpty) {
      return;
    }
    if (!exe.toLowerCase().endsWith('.exe') && sys.windows) {
      note = 'This is not a program file.';
      exe = '';
      return;
    }
    final size = sys.lib.fs.size(exe);
    Uint8List? head;
    if (size != null) {
      final r = sys.lib.fs.openRead(exe);
      try {
        head = r?.read(0, 2);
      } on Object {
        head = null;
      } finally {
        r?.close();
      }
    }
    if (size == null || head == null) {
      note = 'The file cannot be read.';
      exe = '';
      return;
    }
    if (sys.windows && (head.length < 2 || head[0] != 0x4D || head[1] != 0x5A)) {
      note = 'This is not a program file.';
      exe = '';
      return;
    }
    final fits = GameFinder(sys.catalog, sys.lib.fs, versions: sys.lib.versions).fitsForExe(exe);
    if (fits.length == 1) {
      recognized = preset = fits.single;
    } else if (fits.length > 1) {
      ties = fits;
      preset = null;
      note = 'These games fit this program: ${fits.map((d) => d.name).join(', ')}.';
    }
    name = _proposedName();
    icon = null;
  }

  String _proposedName() {
    final p = sys.lib.versions.productNameOf(exe).trim();
    if (p.length >= 2 && p.length <= 60) {
      return p;
    }
    final f = exe.replaceAll(r'\', '/').split('/').last;
    final n = f.toLowerCase().endsWith('.exe') ? f.substring(0, f.length - 4) : f;
    return n.length > 60 ? n.substring(0, 60) : n;
  }

  /// Step 1 "Add" (a known game, G16): the library entry; its id or null.
  String? addKnown() {
    final d = preset;
    if (d == null || exe.isEmpty) {
      return null;
    }
    final e = sys.lib.addExe(d, exe, title: recognized == d ? null : name);
    return addedId = e?.id ?? '';
  }

  /// The program's own icon (G19 reader), scaled (G52).
  Future<void> iconFromExe() async {
    final read = sys.exeIcon;
    final pe = exe.isEmpty ? null : (read != null ? await read(exe) : peIconOf(sys.lib.fs, exe));
    final d = sys.decode;
    icon = pe == null || d == null ? null : await d(pe.png);
  }

  /// Next: the following step after the checks of this one; false (and [note]) when it cannot go on.
  Future<bool> next() async {
    note = '';
    switch (step) {
      case AddStep.program:
        if (exe.isEmpty && editKey == null) {
          note = 'Choose the game\'s program first.';
          return false;
        }
        if (name.isEmpty) {
          name = _proposedName();
        }
        if (icon == null) {
          await iconFromExe();
        }
        step = AddStep.name;
      case AddStep.name:
        final why = nameProblem();
        if (why != null) {
          note = why;
          return false;
        }
        step = AddStep.servers;
        note = _answerNote();
      case AddStep.servers:
        if (server == null && !skipServers) {
          note = 'Find a server first, or Skip.';
          return false;
        }
        if (server?.claimedBy != null) {
          note = 'This is a ${server!.claimedBy!.name} server.';
          return false;
        }
        _preselect();
        step = AddStep.join;
      case AddStep.join:
        final why = skipJoin ? null : templateProblem();
        if (why != null) {
          note = why;
          return false;
        }
        _fillAdvanced();
        step = AddStep.more;
      case AddStep.more:
      case AddStep.import:
        return false;
    }
    return true;
  }

  void back() {
    note = '';
    step = switch (step) {
      AddStep.name => AddStep.program,
      AddStep.servers => AddStep.name,
      AddStep.join => AddStep.servers,
      AddStep.more => AddStep.join,
      AddStep.import => AddStep.program,
      AddStep.program => AddStep.program,
    };
    if (step == AddStep.servers) {
      note = _answerNote();
    }
  }

  /// G53a: the line of the answer step 3 holds (the one Next goes on with); empty without one.
  String _answerNote() {
    final s = server;
    if (s == null) {
      return '';
    }
    return s.claimedBy != null ? 'This is a ${s.claimedBy!.name} server.' : s.line;
  }

  /// One of several answers picked (G53).
  void pick(int i) {
    picked = i;
    note = _answerNote();
  }

  String? nameProblem() {
    final n = name.trim();
    if (n.length < 2 || n.length > 60 || n.codeUnits.any((c) => c < 0x20 || (c >= 0x7F && c <= 0x9F))) {
      return 'Please enter a name (2 to 60 characters).';
    }
    final other = sys.catalog.byName(n);
    if (other != null && other.key != editKey) {
      return 'A game with this name already exists.';
    }
    return null;
  }

  /// G53: [parseServerAddress].
  static (String, int)? parseAddress(String text) => parseServerAddress(text);

  /// Find (G53): asks only the typed address, once; the answers with their families.
  Future<void> find() async {
    final a = parseAddress(address);
    found = const [];
    picked = 0;
    skipServers = false;
    if (a == null) {
      note = address.trim().isEmpty || !address.contains(':') ? 'Add the port: host:port.' : 'This is not an address (host:port).';
      return;
    }
    final ask = sys.ask;
    if (ask == null) {
      note = 'No network here.';
      return;
    }
    asking = true;
    note = 'Asking ${a.$1}:${a.$2} ...';
    try {
      final got = await ask(a.$1, a.$2);
      found = [
        for (final (r, f) in got.take(16))
          FoundServer(r, f, sys.catalog.byName(r.game) != null && sys.catalog.byName(r.game)!.key != editKey ? sys.catalog.byName(r.game) : null),
      ];
    } on Object {
      found = const [];
    } finally {
      asking = false;
    }
    if (found.isEmpty) {
      note = 'No answer. The server may be off, or reHLSW does not know this game\'s query yet.';
    } else if (found.length == 1) {
      note = _answerNote();
    } else {
      note = '${found.length} answers: pick the one that reads right.';
    }
  }

  void skipFind() {
    skipServers = true;
    found = const [];
    note = '';
  }

  /// "Add to NAME" (G53): the program goes to the known game that claims the answer.
  String? addToClaimed() {
    final d = server?.claimedBy;
    if (d == null || exe.isEmpty) {
      return null;
    }
    preset = d;
    return addKnown();
  }

  void _preselect() {
    if (editKey != null) {
      return;
    }
    final f = server?.family ?? '';
    final (j, p) = switch (f) {
      'goldsrc' => (0, 1),
      'q3' || 'q2' || 'qw' || 'd3' => (0, 2),
      'gs1' || 'gs3' => (_bare, _urlPw),
      _ => (0, 0),
    };
    joinForm = j;
    passwordForm = p;
  }

  static String _user(String t) => t.replaceAll('<CONNECTADDRPORT>', '<ADDRPORT>').replaceAll('<CONNECTIP>', '<HOST>').replaceAll('<CONNECTPORT>', '<PORT>');

  static String _tpl(String t) => t.replaceAll('<ADDRPORT>', '<CONNECTADDRPORT>').replaceAll('<HOST>', '<CONNECTIP>').replaceAll('<PORT>', '<CONNECTPORT>');

  List<String> _split(String s) => s.split(' ').where((x) => x.isNotEmpty).toList();

  /// The join template of the choices (G60), null when joins are skipped.
  OwnTemplate? get ownTemplate {
    if (skipJoin) {
      return null;
    }
    final connect = [for (final a in joinForm == _otherJoin ? _split(otherJoin) : joinForms[joinForm].args) _tpl(a)];
    final pw = [for (final a in passwordForm == _ownPw ? _split(ownPassword) : passwordForms[passwordForm].args) _tpl(a)];
    final url = passwordForm == _urlPw;
    final file = exe.replaceAll(r'\', '/').split('/').last;
    return OwnTemplate(
      name: name.trim(),
      type: url ? 'URL' : 'Parameter',
      file: RegExp(r'^[A-Za-z0-9][A-Za-z0-9._\-]{0,59}\.exe$', caseSensitive: false).hasMatch(file) ? file : '',
      connect: connect,
      password: pw,
    );
  }

  String? templateProblem() {
    if (passwordForm == _urlPw && joinForm != _bare) {
      return '?password=X goes with the bare address form only.';
    }
    final t = ownTemplate;
    return t == null ? null : checkOwnTemplate(t.toSection());
  }

  /// The address of the previews: the server of step 3, else 192.168.1.10:27015.
  (String, int) get sampleAt {
    final r = server?.record;
    return r == null || r.port < 1 ? ('192.168.1.10', 27015) : (r.host, r.port);
  }

  /// The full command line of join form [form] (G54), made by the join's own function; '' when it is not usable.
  String previewOf(int form, {int? password}) {
    final saveJ = joinForm, saveP = passwordForm, saveS = skipJoin;
    joinForm = form;
    passwordForm = password ?? passwordForm;
    skipJoin = false;
    try {
      if (templateProblem() != null) {
        return '';
      }
      final t = ownTemplate!;
      final c = _previewCatalog(t);
      final d = c.byKey('addpreview');
      if (d == null) {
        return '';
      }
      final (h, p) = sampleAt;
      const pw = 'QApw7x';
      final args = joinArgsFor(JoinTemplates(c), d, h, p, password: t.password.isEmpty ? '' : pw);
      final prog = exe.isEmpty ? 'game.exe' : exe.replaceAll(r'\', '/').split('/').last;
      return [prog, for (final a in args) a.replaceAll(pw, '<PASSWORD>')].map((x) => x.contains(' ') ? '"$x"' : x).join(' ');
    } finally {
      joinForm = saveJ;
      passwordForm = saveP;
      skipJoin = saveS;
    }
  }

  String get preview => skipJoin ? '' : previewOf(joinForm);

  /// A catalog of the one game and its template, read by the catalog's own reader.
  Catalog _previewCatalog(OwnTemplate t) {
    const g = GameDef(key: 'addpreview', name: 'Add preview', family: 'q3', templateKey: 'own_addpreview');
    final text = 'games:\n${emitGame(g)}join-templates:\n  games:\n${emitOwnTemplate('own_addpreview', t)}';
    return Catalog.build(MapCatalogFiles({'games/index.yml': 'files: [g.yml]\n', 'games/g.yml': text}));
  }

  void _fillAdvanced() {
    final f = server?.family;
    if (f != null) {
      final i = newGameFamilies.indexWhere((x) => x.$2 == f);
      if (i >= 0) {
        family = i;
      }
    }
    if (lanPorts.isEmpty && server != null) {
      lanPorts = '${server!.record.port}';
    }
  }

  String get familyKey => newGameFamilies[family.clamp(0, newGameFamilies.length - 1)].$2;

  /// Read (G55): the zip, tar and tar.gz files of the GitHub release link.
  Future<void> readRelease() async {
    note = '';
    assets = const [];
    asset = 0;
    final f = sys.releaseAssets;
    if (f == null) {
      note = 'No network here.';
      return;
    }
    try {
      assets = await f(downloadLink.trim());
      note = assets.isEmpty ? 'The release has no zip, tar or tar.gz file.' : '';
      _pickAsset(0);
    } on DownloadRefused catch (e) {
      note = e.message;
    } on Object {
      note = 'GitHub does not answer.';
    }
  }

  void _pickAsset(int i) {
    asset = i;
    if (assets.isNotEmpty) {
      downloadSha = assets[i].sha256;
      if (downloadExe.isEmpty) {
        downloadExe = exe.isEmpty ? '' : exe.replaceAll(r'\', '/').split('/').last;
      }
    }
  }

  void pickAsset(int i) => _pickAsset(i.clamp(0, assets.isEmpty ? 0 : assets.length - 1));

  /// The client of the download fields (G61), null when there is none; [why] gets the reason it is not usable.
  OwnClient? client({void Function(String why)? why}) {
    final link = downloadLink.trim();
    if (link.isEmpty) {
      return null;
    }
    final url = assets.isNotEmpty ? assets[asset.clamp(0, assets.length - 1)].url : link;
    final c = OwnClient(
      title: name.trim(),
      name: name.trim(),
      exe: downloadExe.trim().isNotEmpty ? downloadExe.trim() : exe.replaceAll(r'\', '/').split('/').last,
      url: url,
      sha256: downloadSha.trim().toLowerCase(),
    );
    final w = checkOwnClient(_key(), c);
    if (w != null) {
      why?.call(w);
      return null;
    }
    return c;
  }

  String _key() => editKey ?? newGameKey(name, (k) => sys.catalog.byKey(k) != null || !GameKeys.validNew(k) || sys.shippedKeys.contains(k));

  /// The game as it will be written; [why] gets the reason it cannot be.
  GameDef? game({void Function(String why)? why}) {
    final n = name.trim();
    final nw = nameProblem();
    if (nw != null) {
      why?.call(nw);
      return null;
    }
    final key = _key();
    var f = server?.family ?? (advanced ? familyKey : '');
    if (f.isEmpty) {
      f = editKey != null ? (sys.catalog.byKey(editKey!)?.family ?? 'goldsrc') : 'goldsrc';
    }
    final ports = <int>[
      for (final x in lanPorts.split(RegExp('[, ]+')).where((x) => x.isNotEmpty)) int.tryParse(x) ?? -1,
    ];
    if (ports.length > 4 || ports.any((p) => p < 1 || p > 65535)) {
      why?.call('LAN ports: up to 4 numbers between 1 and 65535.');
      return null;
    }
    var src = '';
    var folder = '';
    QueryTemplateDef? q;
    if (advanced && (masters.trim().isNotEmpty || extra.trim().isNotEmpty || familyKey == 'tpl')) {
      final (s, fo, w) = newGameSource(familyKey, n, masterType: masterType, masters: masters, extra: extra, extra2: extra2, template: template);
      if (w != null) {
        why?.call(w);
        return null;
      }
      src = s;
      folder = fo;
      f = familyKey;
      q = familyKey == 'tpl' ? template : null;
    } else if (editKey != null) {
      final old = sys.catalog.byKey(editKey!);
      src = old?.onlineSource ?? '';
      folder = old?.folders?.firstOrNull ?? '';
      q = old?.query;
    }
    final t = ownTemplate;
    return GameDef(
      key: key,
      name: n,
      family: f,
      lanPorts: ports,
      onlineSource: src,
      folders: folder.isEmpty ? null : [folder],
      query: q,
      templateKey: t == null ? '' : ownTemplateKey(key),
    );
  }

  /// The summary before Add (G55).
  List<String> summary() {
    final s = server;
    final d = game();
    final c = client();
    final fam = s?.family ?? (advanced ? familyKey : '');
    return <String>[
      'Name: ${name.trim()}',
      if (s != null) 'Servers: ${_familyName(fam)} style on port ${s.record.port}' else if (d != null && d.onlineSource.isNotEmpty) 'Servers: ${_familyName(fam)} style, lists from ${listHostsOf(d).join(', ')}' else 'No server list',
      if (skipJoin) 'Joins: not set' else 'Joins with: ${joinForm == _otherJoin ? otherJoin.trim() : joinForms[joinForm].label}${passwordForm == 0 ? '' : ', password ${passwordForm == _ownPw ? ownPassword.trim() : passwordForms[passwordForm].label}'}',
      if (c != null) 'Download: ${httpsHost(c.url)}' else 'Download: none',
    ];
  }

  static String _familyName(String f) => switch (f) {
    'goldsrc' => 'Half-Life / Source',
    'q3' => 'Quake 3',
    'q2' => 'Quake 2',
    'qw' => 'QuakeWorld',
    'd3' => 'Doom 3',
    'gs1' => 'GameSpy v1',
    'gs3' => 'GameSpy v3',
    'tpl' => 'own template',
    '' => 'no',
    _ => f,
  };

  // Writing (G56).

  /// "Add without servers" (G52): a launcher entry only.
  Future<String?> addWithoutServers() async {
    skipServers = true;
    found = const [];
    skipJoin = true;
    advanced = false;
    downloadLink = '';
    return add();
  }

  /// Add (or Save in Edit): writes the game; null = done ([addedKey], [addedId]), else the reason shown.
  Future<String?> add() async {
    String? why;
    final d = game(why: (w) => why = w);
    if (d == null) {
      return note = why ?? 'The game cannot be added.';
    }
    if (!skipJoin) {
      final tw = templateProblem();
      if (tw != null) {
        return note = tw;
      }
    }
    String? cw;
    final c = client(why: (w) => cw = w);
    if (cw != null) {
      return note = cw!;
    }
    final err = writeGame(d, ownTemplate, c, icon);
    if (err != null) {
      return note = err;
    }
    addedKey = d.key;
    final def = sys.catalog.byKey(d.key);
    if (def != null && exe.isNotEmpty && editKey == null && !sys.lib.lib.hasProgram(exe)) {
      final e = sys.lib.addExe(def, exe, title: d.name);
      addedId = e?.id ?? '';
    }
    if (launchOptions.trim().isNotEmpty) {
      for (final e in sys.lib.lib.entries.where((x) => x.gameKey == d.key)) {
        e.launchOptions = quoteArgs(extraArgs(launchOptions)); // 07 J10i: checked, then written back as typed (quotes kept)
      }
      sys.lib.lib.save();
    }
    sys.lib.touched();
    return null;
  }

  /// G56: the game block and template into games_user.yml, the client file, the icon; then the files read again.
  String? writeGame(GameDef d, OwnTemplate? t, OwnClient? c, IconPair? pic) {
    final fs = sys.fs;
    final size = fs.size(sys.gamesUser) ?? 0;
    if (size > 4 * 1024 * 1024) {
      return 'games_user.yml is larger than 4 MB.';
    }
    final b = size == 0 ? null : fs.read(sys.gamesUser, max: 4 * 1024 * 1024);
    if (size > 0 && b == null) {
      return 'games_user.yml could not be read.';
    }
    var text = b == null ? '' : utf8.decode(b, allowMalformed: true);
    final g = upsertGameText(text, d);
    if (g.error != null) {
      return g.error;
    }
    text = g.text!;
    const path = ['join-templates', 'games'];
    if (t != null) {
      final r = upsertNestedBlock(text, path, ownTemplateKey(d.key), emitOwnTemplate(ownTemplateKey(d.key), t));
      if (r.error != null) {
        return r.error;
      }
      text = r.text!;
    } else {
      text = removeNestedBlock(text, path, ownTemplateKey(d.key)) ?? text;
    }
    try {
      fs.writeAtomic(sys.gamesUser, utf8.encode(text));
      final cf = pjoin(sys.clientDir, ownManifestName(d.key));
      if (c != null) {
        fs.mkdirs(sys.clientDir);
        fs.writeAtomic(cf, utf8.encode(emitOwnManifest(d.key, c, servers: d.lanPorts.isNotEmpty || d.onlineSource.isNotEmpty)));
      } else if (fs.exists(cf)) {
        fs.delete(cf);
      }
      if (pic != null) {
        fs.mkdirs(sys.iconDir);
        fs.writeAtomic(pjoin(sys.iconDir, 'game-${d.key}-32.png'), pic.px32);
        fs.writeAtomic(pjoin(sys.iconDir, 'game-${d.key}-16.png'), pic.px16);
      }
    } on Object catch (e) {
      logFailure('Add game: write', e);
      return 'The game could not be written: ${plainFailure(e)}';
    }
    sys.lib.forgetGameIcon(d.key);
    sys.reload?.call();
    sys.lib.reloadClients();
    return null;
  }

  // Own games (G57).

  /// Edit game...: the window at step 2 with the game's values.
  void edit(String key) {
    final d = sys.catalog.byKey(key);
    if (d == null) {
      return;
    }
    editKey = key;
    name = d.name;
    exe = sys.lib.lib.entries.where((e) => e.gameKey == key && e.exePath.isNotEmpty).firstOrNull?.exePath ?? '';
    lanPorts = d.lanPorts.take(4).join(', ');
    final fi = newGameFamilies.indexWhere((x) => x.$2 == d.family);
    family = fi < 0 ? 0 : fi;
    skipServers = true;
    final t = JoinTemplates(sys.catalog).games[d.templateKey];
    skipJoin = t is! Map;
    if (t is Map) {
      List<String> back(Object? v) => v is List ? [for (final x in v) '$x'.replaceAll('<CONNECTADDRPORT>', '<ADDRPORT>').replaceAll('<CONNECTIP>', '<HOST>').replaceAll('<CONNECTPORT>', '<PORT>')] : const [];
      final c = back(t['connect']), p = back(t['password']);
      final ji = joinForms.indexWhere((f) => f.args.join(' ') == c.join(' ') && f.args.isNotEmpty);
      joinForm = ji < 0 ? _otherJoin : ji;
      otherJoin = ji < 0 ? c.join(' ') : '';
      final pi = passwordForms.indexWhere((f) => f.args.join(' ') == p.join(' '));
      passwordForm = pi < 0 ? _ownPw : pi;
      ownPassword = pi < 0 ? p.join(' ') : '';
    }
    final ct = sys.fs.read(pjoin(sys.clientDir, ownManifestName(key)), max: maxManifestBytes);
    final c = ct == null ? null : readOwnClient(utf8.decode(ct, allowMalformed: true));
    if (c != null) {
      keptClient = c;
      downloadLink = c.url;
      downloadSha = c.sha256;
      downloadExe = c.exe;
    }
    final i32 = sys.fs.read(pjoin(sys.iconDir, 'game-$key-32.png'), max: 1 << 20);
    final i16 = sys.fs.read(pjoin(sys.iconDir, 'game-$key-16.png'), max: 1 << 20);
    icon = i32 == null || i16 == null ? null : (px32: i32, px16: i16);
    step = AddStep.name;
  }

  /// Remove game (G57, asked first by the window): its blocks, template, client file, icon and library entries.
  String? remove(String key) {
    if (!sys.isOwn(key)) {
      return 'Only games you added yourself can be removed.';
    }
    final fs = sys.fs;
    final b = fs.read(sys.gamesUser, max: 4 * 1024 * 1024);
    if (b == null) {
      return 'games_user.yml could not be read.';
    }
    var text = utf8.decode(b, allowMalformed: true);
    text = removeGameText(text, key) ?? text;
    text = removeNestedBlock(text, const ['join-templates', 'games'], ownTemplateKey(key)) ?? text;
    try {
      fs.writeAtomic(sys.gamesUser, utf8.encode(text));
      for (final p in [
        pjoin(sys.clientDir, ownManifestName(key)),
        pjoin(sys.iconDir, 'game-$key-32.png'),
        pjoin(sys.iconDir, 'game-$key-16.png'),
      ]) {
        if (fs.exists(p)) {
          fs.delete(p);
        }
      }
    } on Object catch (e) {
      logFailure('Remove game', e);
      return 'The game could not be removed: ${plainFailure(e)}';
    }
    final name = sys.catalog.byKey(key)?.name ?? '';
    final ids = [for (final e in sys.lib.lib.entries.where((e) => e.gameKey == key).toList()) e.id];
    for (final id in ids) {
      sys.lib.removeEntry(id, tell: false);
    }
    sys.lib.lib.save();
    sys.lib.forgetGameIcon(key);
    sys.reload?.call();
    sys.lib.reloadClients();
    // 08 G57a: no setting, list or row names the game any more
    sys.lib.onRemoved?.call(key, name, ids);
    sys.lib.touched();
    return null;
  }

  // Export and import (G58, G59).

  /// The file name of an export: the title (letters, digits, blank, _, -), else the key.
  static String exportName(GameDef d) {
    final n = d.name.replaceAll(RegExp(r'[^A-Za-z0-9 _\-]'), '').trim().replaceAll(RegExp(' +'), ' ');
    return n.isEmpty ? d.key : (n.length > 60 ? n.substring(0, 60).trim() : n);
  }

  /// The two files of an export into [dir]: (yml, png).
  (String, String) exportFiles(String key, String dir) {
    final d = sys.catalog.byKey(key);
    final n = d == null ? key : exportName(d);
    return (pjoin(dir, '$n.rehlsw-game.yml'), pjoin(dir, '$n.png'));
  }

  /// Export game... (G58): null = written, else the reason. [replace]: the window asked about existing files.
  String? export(String key, String dir, {bool replace = false}) {
    final d = sys.catalog.byKey(key);
    if (d == null || !sys.isOwn(key)) {
      return 'Only games you added yourself can be exported.';
    }
    final (yml, png) = exportFiles(key, dir);
    if (!replace && (sys.fs.exists(yml) || sys.fs.exists(png))) {
      return 'exists';
    }
    final t = JoinTemplates(sys.catalog).games[d.templateKey];
    OwnTemplate? tpl;
    if (t is Map && checkOwnTemplate({for (final e in t.entries) '${e.key}': e.value}) == null) {
      List<String> l(Object? v) => v is List ? [for (final x in v) '$x'] : const [];
      tpl = OwnTemplate(name: '${t['name']}', type: '${t['type'] ?? 'Parameter'}', file: t['file'] is String ? t['file'] as String : '', connect: l(t['connect']), password: l(t['password']));
    }
    final ct = sys.fs.read(pjoin(sys.clientDir, ownManifestName(key)), max: maxManifestBytes);
    final c = ct == null ? null : readOwnClient(utf8.decode(ct, allowMalformed: true));
    final i32 = sys.fs.read(pjoin(sys.iconDir, 'game-$key-32.png'), max: 1 << 20);
    try {
      sys.fs.writeAtomic(yml, utf8.encode(emitShareFile(d, template: tpl, client: c)));
      if (i32 != null) {
        sys.fs.writeAtomic(png, i32);
      }
    } on Object catch (e) {
      logFailure('Export game', e);
      return 'The game could not be exported: ${plainFailure(e)}';
    }
    return null;
  }

  /// G59: reads a game file (and its picture) and shows what it holds; nothing is written.
  Future<void> importFile(String path) async {
    imported = null;
    importedIcon = null;
    final size = sys.fs.size(path);
    if (size == null) {
      note = 'The file cannot be read.';
      return;
    }
    if (size > maxShareBytes) {
      note = 'The game file is larger than 256 KB.';
      return;
    }
    final b = sys.fs.read(path, max: maxShareBytes);
    if (b == null) {
      note = 'The file cannot be read.';
      return;
    }
    final file = path.replaceAll(r'\', '/').split('/').last;
    final text = utf8.decode(b, allowMalformed: true);
    final r = readShareFile(text, file, families: sys.families, catalog: sys.catalog, isOwn: sys.isOwn);
    if (r.error != null) {
      note = r.error!;
      return;
    }
    imported = r;
    importedIcon = await _importIcon('${path.substring(0, path.length - '.rehlsw-game.yml'.length)}.png');
    name = r.game!.name;
    step = AddStep.import;
    note = '';
  }

  /// The PNG beside a game file (G59): at most 1 MB and 256 x 256 by its header, checked before decoding.
  Future<IconPair?> _importIcon(String png) async {
    final s = sys.fs.size(png);
    if (s == null || s > 1 << 20) {
      return null;
    }
    final b = sys.fs.read(png, max: 1 << 20);
    if (b == null || b.length < 24 || b[0] != 0x89 || b[1] != 0x50 || b[2] != 0x4E || b[3] != 0x47) {
      return null;
    }
    final wh = imageSize(b);
    if (wh == null || wh.$1 < 1 || wh.$2 < 1 || wh.$1 > 256 || wh.$2 > 256) {
      return null;
    }
    final d = sys.decode;
    return d == null ? null : d(b);
  }

  /// The lines the import window shows (G59).
  List<String> importLines() {
    final r = imported;
    if (r == null) {
      return const [];
    }
    final g = r.game!;
    final hosts = listHostsOf(g);
    final t = r.template;
    return <String>[
      'Name: ${g.name}',
      if (g.lanPorts.isNotEmpty || g.onlineSource.isNotEmpty) 'Servers: ${_familyName(g.family)} style${g.lanPorts.isEmpty ? '' : ' on port ${g.lanPorts.first}'}' else 'No server list',
      if (hosts.isNotEmpty) 'Lists from: ${hosts.join(', ')}',
      if (t != null) 'Joins with: ${[...t.password, ...t.connect].map(_user).join(' ')}' else if (g.joinArgs.isNotEmpty) 'Joins with: ${g.joinArgs.join(' ')}' else 'Joins: not set',
      if (r.client != null) 'Downloads from: ${httpsHost(r.client!.url)}' else 'Download: none',
    ];
  }

  /// G59: an own game of the key exists: the window asks "NAME exists already. Replace it?".
  bool get importReplaces => imported?.game != null && sys.catalog.byKey(imported!.game!.key) != null;

  /// Add of the import (after the question when [importReplaces]): only into the data folder.
  String? applyImport({bool replace = false}) {
    final r = imported;
    if (r == null) {
      return note = 'Nothing to add.';
    }
    if (importReplaces && !replace) {
      return note = '${r.game!.name} exists already.';
    }
    final err = writeGame(r.game!, r.template, r.client, importedIcon);
    if (err != null) {
      return note = err;
    }
    addedKey = r.game!.key;
    sys.lib.touched();
    return null;
  }
}
