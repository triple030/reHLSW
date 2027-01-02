import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show BanList, Blacklists, BoundLog, Catalog, History, IgnoredServers, LaunchSpec, MapCatalogFiles, NamedLists, ProcessLauncher, ProtectedStore, QueryEnv, knownBlacklists;
import 'package:rehlsw_platform/pure.dart' as plat;

import 'core/ban_store.dart';
import 'core/desktop_platform.dart' show isSafeHttpsUrl;
import 'core/desktop_web.dart' show openProgramLink;
import 'core/geo_service.dart';
import 'core/host_caps.dart' show needsDesktopNote;
import 'core/lang.dart';
import 'core/log_redact.dart';
import 'core/servers_model.dart';
import 'core/settings_controller.dart';
import 'core/ui_settings.dart';
import 'theme/pixel_font.dart' show PixelFont;
import 'theme/tracker_scheme.dart';
import 'ui/app_shell.dart';
import 'ui/classic/font_watch.dart';
import 'ui/games/game_icon_of.dart';
import 'ui/servers/list_files_io.dart' if (dart.library.js_interop) 'ui/servers/list_files_web.dart';
import 'ui/servers/servers_window.dart';
import 'ui/settings/settings_window.dart';
import 'ui/widgets/paint.dart';
import 'ui/window/resize_watch.dart';
import 'ui/window/window_frame.dart';
import 'ui/window/window_views.dart';
import 'web/browser.dart';
import 'web/web_fetch.dart';
import 'web/web_fs.dart';
import 'web/web_links.dart' show isLegacyOfficialFeedUrl, webFeedUrlFrom;
import 'web/web_net.dart';
import 'web/web_network.dart';
import 'web/web_stage.dart';

/// The folder of the user's files as the program sees it; `WebFs` keeps it in the browser.
const String _userDir = 'user';

/// The folder name the shipped icons are known by.
const String _iconDir = 'icons';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // the console of the browser is the error log of a page
  FlutterError.onError = (d) => debugPrint(redactAll('${d.exception}\n${d.stack}'));
  PlatformDispatcher.instance.onError = (e, st) {
    debugPrint(redactAll('$e\n$st'));
    return true;
  };
  try {
    await BrowserContextMenu.disableContextMenu();
  } on Object catch (e) {
    debugPrint('Context menu: $e');
  }
  BoundLog.sink = (line) => debugPrint(redactAll(line));
  // while an edge of the window is dragged the costly parts keep their last layout
  ResizeWatch.instance.start();
  // another zoom of the page can mean other faces for the 2003 look
  PixelFont.watch();
  // a browser fetches the face of a script (CJK) when a text first needs it: the painted texts of 2003 follow
  watchSystemFonts();

  final fs = WebFs(_userDir);
  final store = plat.SettingsStore(fs: fs, dir: _userDir, errorLine: debugPrint)..load();
  final settings = store.current;
  final langs = Lang.files(fs, '', _userDir);

  GameIcon.dir = _iconDir;
  ServersModel.iconExists = GameIcon.exists;
  final lang = settings.language.trim();
  final needsRemoteLang = lang.isNotEmpty && lang.toLowerCase() != 'english';
  final (shippedBytes, _, _) = await (
    fetchAsset('shipped_catalog.json'),
    GameIconCache.warm(_iconDir),
    // Bound pre-runApp language load so slow/offline translation fetches never stall cold start;
    // the in-flight request still updates the UI reactively if it completes later.
    needsRemoteLang
        ? Lang.loadStartupRemote(langs, requested: settings.language, currentLanguage: () => settings.language)
        : Future<void>.value(),
  ).wait;
  final shipped = _texts(shippedBytes);
  if (shipped.isEmpty || shipped['games/index.yml'] == null) {
    leaveKeysToBrowser();
    runApp(const _NoFiles());
    return;
  }

  TrackerSchemeRegistry.loadUserDir(fs, _userDir);
  var suppressSave = false;
  void saveSoon() {
    if (!suppressSave) {
      store.saveSoon();
    }
  }

  final ui = UiSettings(settings, save: saveSoon);
  if (isLegacyOfficialFeedUrl(settings.get('masters.feedUrl'))) {
    settings.set('masters.feedUrl', '');
    saveSoon();
  }
  final catalog = Catalog.build(MapCatalogFiles(shipped));
  final net = WebNet(
    QueryEnv(catalog: catalog, net: const WebNetwork(), clock: WebClock()),
    blacklists: Blacklists.fromTexts(<String, String>{for (final (file, _, _) in knownBlacklists) file: ?shipped[file]}),
    bans: BanList(FsTextStore(fs, _userDir)),
    feedUrl: () => webFeedUrlFrom(settings.get('masters.feedUrl')),
    remoteBanlistEnabled: () => settings.getBool('masters.remoteBanlist', true),
  );
  final model = ServersModel(catalog: catalog, net: net, settings: settings, fs: fs, userDir: _userDir, save: saveSoon);
  SettingsController.webResetDefaults = () {
    suppressSave = true;
    try {
      store.reset();
      final prevChanged = model.lists.changed;
      final prevRefused = model.lists.refused;
      model
        ..lists = (NamedLists()
          ..changed = prevChanged
          ..refused = prevRefused)
        ..ignored = IgnoredServers()
        ..history = History(now: model.now)
        ..resetSessionState()
        ..resetFilters()
        ..setFilters(fake: true);
      prevChanged?.call();
      store.reset();
      fs.clearUserStorage();
      net
        ..clearMasters()
        ..resetBans(BanList(FsTextStore(fs, _userDir)));
      model.rejudgeInternet();
      Lang.load(langs, 'English');
      GeoService.instance.setEnabled(true);
      TrackerSchemeRegistry.loadUserDir(fs, _userDir);
      ui
        ..setPreviewScheme(null)
        ..notifyThemesChanged();
      model.syncGeoSettings(persist: false);
      model.syncHideFakePlayers(persist: false);
    } finally {
      suppressSave = false;
    }
    model.touched();
    unawaited(
      net.refreshRemoteBanlist(force: true).then((changed) {
        if (changed) {
          model.rejudgeInternet();
        }
      }).catchError((Object _) {}),
    );
    unawaited(
      net.refreshFeedIndex(force: true).then((changed) {
        if (changed) {
          model.touched();
        }
      }).catchError((Object _) {}),
    );
  };
  if (fs.blocked) {
    model.refusedAtStart();
  }
  store.onSaved = (ok) => model.saved(store.fileName, ok);
  model.retryWith(store.fileName, store.saveNow);
  // another tab saved or cleared its settings, lists, history, or ignored servers: follow it
  fs.onOtherTab = (path) {
    if (path == store.path) {
      store.takeOver(resetIfMissing: true);
    } else if (path == plat.joinPath(_userDir, 'favorites.json')) {
      model.takeOverLists();
    } else if (path == plat.joinPath(_userDir, 'history.json')) {
      model.takeOverHistory();
    } else if (path == plat.joinPath(_userDir, 'ignored.txt')) {
      model.takeOverIgnored();
    }
  };
  store.onTakenOver = () {
    if (Lang.remoteKeyOf(settings.language) != Lang.key) {
      Lang.load(langs, settings.language);
    }
    GeoService.instance.setEnabled(settings.getBool(GeoService.enabledSettingKey, true));
    model.syncGeoSettings(persist: false);
    model.syncHideFakePlayers(persist: false);
    ui.notifyThemesChanged();
    model.touched();
  };
  openMasterServers = (k) => SettingsHost.openAtMasters(k, () => WindowViews.instance.openSettings?.call());

  pickAskedGame(model, Uri.base);

  // a closed tab says no more than this. Without a change of its own it writes nothing: another tab may have
  void flush() {
    if (store.pending) {
      store.saveNow();
    }
  }

  AppLifecycleListener(onHide: flush);
  onPageHide(flush);
  runApp(RehlswWebApp(ui: ui, model: model));
  unawaited(
    net.refreshFeedIndex().then((changed) {
      if (changed) {
        model.touched();
        if (model.tab == ServersTab.internet &&
            model.game.isNotEmpty &&
            model.internetList?.note == needsDesktopNote &&
            !model.desktopOnly(model.game)) {
          unawaited(model.refreshAll());
        }
      }
    }).catchError((Object _) {}),
  );
  if (!needsRemoteLang) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(Lang.loadRemoteNames());
    });
  }
  if (fs.blocked) {
    WidgetsBinding.instance.addPostFrameCallback((_) => model.warn(ServersModel.notKept));
  }
}

/// `?game=counterstrike16`: the list a shared address names, as if picked in the sidebar.
void pickAskedGame(ServersModel model, Uri address) {
  final asked = (address.queryParameters['game'] ?? '').trim();
  final game = asked.isEmpty ? null : model.catalog.byKey(asked.toLowerCase()) ?? model.catalog.byName(asked);
  if (game != null) {
    model
      ..setTab(ServersTab.internet)
      ..pickGame(game.name);
  }
}

/// The shipped texts by their names (`games/index.yml`); empty when they could not be had.
Map<String, String> _texts(Uint8List? bytes) {
  if (bytes == null) {
    return const <String, String>{};
  }
  try {
    final j = jsonDecode(utf8.decode(bytes));
    return <String, String>{
      if (j is Map)
        for (final e in j.entries)
          if (e.key case final String k)
            if (e.value case final String v) k: v,
    };
  } on FormatException {
    return const <String, String>{};
  }
}

/// Links only: a page starts no programs.
class _LinkLauncher implements ProcessLauncher {
  const _LinkLauncher();

  @override
  Future<String?> start(LaunchSpec spec) async => 'Only in the desktop app.';

  @override
  Future<String?> open(String url) async {
    if (isSafeHttpsUrl(url)) {
      openTab(url);
      return null;
    }
    return openProgramLink(url) ? null : 'This address cannot be joined.';
  }
}

/// Passwords of this visit. `localStorage` keeps them readable for every script of the page, so they end with the tab.
class _TabSecrets implements ProtectedStore {
  final Map<String, String> _all = <String, String>{};

  @override
  String? read(String name) => _all[name];

  @override
  bool write(String name, String value) {
    _all[name] = value;
    return true;
  }

  @override
  void remove(String name) => _all.remove(name);
}

/// The Servers window as the whole page.
class RehlswWebApp extends StatefulWidget {
  const RehlswWebApp({super.key, required this.ui, required this.model});

  final UiSettings ui;
  final ServersModel model;

  @override
  State<RehlswWebApp> createState() => _RehlswWebAppState();
}

class _RehlswWebAppState extends State<RehlswWebApp> {
  final _TabSecrets _secrets = _TabSecrets();

  /// The entry was in an overlay. `mounted` is already false when the whole page goes, and the entry still has to be removed.
  bool _placed = false;

  late final OverlayEntry _window = OverlayEntry(
    builder: (context) {
      _placed = true;
      return TextSizeKeys(
        ui: widget.ui,
        closeKeys: false,
        child: Skin(
          ui: widget.ui,
          child: WebStage(
            minOf: () => widget.ui.serversMin,
            responsive: true,
            // the overlay of the frame stays in view: the window scrolls inside it, its dialogs and menus do not
            child: WindowFrame(
              paintFrame: false,
              allowSmooth: false,
              child: StageScroll(
                minOf: () => widget.ui.serversMin,
                responsive: true,
                child: ServersWindow(
                  model: widget.model,
                  ui: widget.ui,
                  files: const ListFiles(''),
                  launcher: const _LinkLauncher(),
                  store: _secrets,
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  @override
  void dispose() {
    if (_placed) {
      _window.remove();
    }
    _window.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: const ScrollBehavior().copyWith(scrollbars: false),
    child: WidgetsApp(
      title: 'reHLSW Web',
      color: widget.ui.colors.frame,
      debugShowCheckedModeBanner: false,
      builder: (context, _) => Overlay(initialEntries: <OverlayEntry>[_window]),
    ),
  );
}

/// The files of the site did not arrive: nothing can be listed without the games.
class _NoFiles extends StatelessWidget {
  const _NoFiles();

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: Text(
        tr('The files of this page could not be loaded. Reload the page.'),
        style: const TextStyle(color: Color(0xFFD0D0D0), fontSize: 13),
      ),
    ),
  );
}
