/// One game of the catalog (01-game-catalog rule 4).
library;

const Object _unset = Object();

/// The query template of a game of family tpl (02-queries tpl), as data.
class QueryTemplateDef {
  const QueryTemplateDef({
    this.transport = 'udp',
    this.request = '',
    this.header = '',
    this.format = 'kv',
    this.delim = r'\',
    this.masterUrl = '',
    this.masterPath = '',
    this.portOffset = 0,
    this.fields = const {},
  });
  final String transport, request, header, format, delim, masterUrl, masterPath;
  final int portOffset;
  final Map<String, String> fields;

  QueryTemplateDef copyWith({
    String? transport,
    String? request,
    String? header,
    String? format,
    String? delim,
    String? masterUrl,
    String? masterPath,
    int? portOffset,
    Map<String, String>? fields,
  }) =>
      QueryTemplateDef(
        transport: transport ?? this.transport,
        request: request ?? this.request,
        header: header ?? this.header,
        format: format ?? this.format,
        delim: delim ?? this.delim,
        masterUrl: masterUrl ?? this.masterUrl,
        masterPath: masterPath ?? this.masterPath,
        portOffset: portOffset ?? this.portOffset,
        fields: fields ?? this.fields,
      );

  Map<String, Object?> toJson() => {
        'Transport': transport,
        'Request': request,
        'Header': header,
        'Format': format,
        'Delim': delim,
        'MasterUrl': masterUrl,
        'MasterPath': masterPath,
        'PortOffset': portOffset,
        'Fields': fields,
      };
}

class GameDef {
  const GameDef({
    required this.key,
    required this.name,
    this.family = '',
    this.lanPorts = const [],
    this.titles = const [],
    this.joinArgs = const [],
    this.onlineSource = '',
    this.folders,
    this.minProto = 0,
    this.maxProto = 255,
    this.templateKey = '',
    this.match,
    this.names,
    this.modes,
    this.versions,
    this.builds,
    this.launchers,
    this.query,
    this.icon,
    this.headingStyle = '',
    this.download,
    this.fetch,
    this.config,
    this.redist,
    this.steamApp = 0,
    this.priority = 0,
    this.probe,
    this.queryPorts,
    this.strict = false,
    this.passwordMode = '',
    this.steamRun = false,
    this.antiCheat = false,
    this.connectPort = '',
    this.steamExe,
  });

  final String key, name, family;
  final List<int> lanPorts;
  final List<String> titles, joinArgs;
  final String onlineSource;
  final List<String>? folders;
  final int minProto, maxProto;
  final String templateKey;

  /// Rules (JSON form: map, list, text, number) of identify: match.
  final Object? match;
  final Object? names;
  final Map<String, String>? modes, versions, builds, launchers;
  final QueryTemplateDef? query;
  final String? icon;
  final String headingStyle;
  final String? download, fetch;
  final List<String>? config, redist;
  final int steamApp, priority;
  final String? probe;
  final List<String>? queryPorts;
  final bool strict;
  final String passwordMode;
  final bool steamRun;
  final bool antiCheat;
  final String connectPort;
  final String? steamExe;

  GameDef copyWith({
    String? name,
    String? family,
    List<int>? lanPorts,
    List<String>? titles,
    List<String>? joinArgs,
    String? onlineSource,
    Object? folders = _unset,
    int? minProto,
    int? maxProto,
    String? templateKey,
    Object? match = _unset,
    Object? names = _unset,
    Object? modes = _unset,
    Object? versions = _unset,
    Object? builds = _unset,
    Object? launchers = _unset,
    Object? query = _unset,
    Object? icon = _unset,
    String? headingStyle,
    Object? download = _unset,
    Object? fetch = _unset,
    Object? config = _unset,
    Object? redist = _unset,
    int? steamApp,
    int? priority,
    Object? probe = _unset,
    Object? queryPorts = _unset,
    bool? strict,
    String? passwordMode,
    bool? steamRun,
    bool? antiCheat,
    String? connectPort,
    Object? steamExe = _unset,
  }) =>
      GameDef(
        key: key,
        name: name ?? this.name,
        family: family ?? this.family,
        lanPorts: lanPorts ?? this.lanPorts,
        titles: titles ?? this.titles,
        joinArgs: joinArgs ?? this.joinArgs,
        onlineSource: onlineSource ?? this.onlineSource,
        folders: identical(folders, _unset) ? this.folders : folders as List<String>?,
        minProto: minProto ?? this.minProto,
        maxProto: maxProto ?? this.maxProto,
        templateKey: templateKey ?? this.templateKey,
        match: identical(match, _unset) ? this.match : match,
        names: identical(names, _unset) ? this.names : names,
        modes: identical(modes, _unset) ? this.modes : modes as Map<String, String>?,
        versions: identical(versions, _unset) ? this.versions : versions as Map<String, String>?,
        builds: identical(builds, _unset) ? this.builds : builds as Map<String, String>?,
        launchers: identical(launchers, _unset) ? this.launchers : launchers as Map<String, String>?,
        query: identical(query, _unset) ? this.query : query as QueryTemplateDef?,
        icon: identical(icon, _unset) ? this.icon : icon as String?,
        headingStyle: headingStyle ?? this.headingStyle,
        download: identical(download, _unset) ? this.download : download as String?,
        fetch: identical(fetch, _unset) ? this.fetch : fetch as String?,
        config: identical(config, _unset) ? this.config : config as List<String>?,
        redist: identical(redist, _unset) ? this.redist : redist as List<String>?,
        steamApp: steamApp ?? this.steamApp,
        priority: priority ?? this.priority,
        probe: identical(probe, _unset) ? this.probe : probe as String?,
        queryPorts: identical(queryPorts, _unset) ? this.queryPorts : queryPorts as List<String>?,
        strict: strict ?? this.strict,
        passwordMode: passwordMode ?? this.passwordMode,
        steamRun: steamRun ?? this.steamRun,
        antiCheat: antiCheat ?? this.antiCheat,
        connectPort: connectPort ?? this.connectPort,
        steamExe: identical(steamExe, _unset) ? this.steamExe : steamExe as String?,
      );

  /// Every field, named as in the reference record of catalog-effective/catalog.json.
  Map<String, Object?> toJson() => {
        'Key': key,
        'Name': name,
        'Family': family,
        'LanPorts': lanPorts,
        'Titles': titles,
        'JoinArgs': joinArgs,
        'OnlineSource': onlineSource,
        'Folders': folders,
        'MinProto': minProto,
        'MaxProto': maxProto,
        'TemplateKey': templateKey,
        'Match': match,
        'Names': names,
        'Modes': modes,
        'Versions': versions,
        'Builds': builds,
        'Launchers': launchers,
        'Query': query?.toJson(),
        'Icon': icon,
        'HeadingStyle': headingStyle,
        'Download': download,
        'Fetch': fetch,
        'Config': config,
        'Redist': redist,
        'SteamApp': steamApp,
        'Priority': priority,
        'Probe': probe,
        'QueryPorts': queryPorts,
        'Strict': strict,
        if (passwordMode.isNotEmpty) 'PasswordMode': passwordMode,
        if (steamRun) 'SteamRun': steamRun,
        if (antiCheat) 'AntiCheat': antiCheat,
        if (connectPort.isNotEmpty) 'ConnectPort': connectPort,
        if (steamExe != null && steamExe!.isNotEmpty) 'SteamExe': steamExe,
      };
}
