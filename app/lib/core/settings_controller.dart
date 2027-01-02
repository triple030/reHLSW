import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import '../theme/colour_model.dart';
import '../theme/tracker_scheme.dart';
import '../web/web_links.dart' show isLegacyOfficialFeedUrl, webDefaultFeedUrl, webFeedUrlFrom;
import 'desktop.dart';
import 'feed_auth.dart';
import 'geo_service.dart';
import 'host_bridge.dart' show AddGameFlow, AddGameHooks, AddGameSys, AppLibrary, hostHasDesktop;
import 'lang.dart';
import 'rows.dart';
import 'server_net.dart' show feedUrlFrom, feedUrlOf, isFeedDisabled, steamKeyOf;
import 'servers_model.dart';
import 'steam_key.dart';
import 'ui_settings.dart';
import 'version.dart';

/// Tabs of the Settings window (13 S19).
enum SettingsTab {
  interfaceTab('General'),
  masters('Master Servers'),
  games('Supported Games');

  const SettingsTab(this.label);
  final String label;

  /// Desktop-only tabs shown as muted previews in Web Lite.
  bool get desktopOnly => this != interfaceTab;

  /// All tabs are always shown (Desktop-only tabs show a muted preview in Web Lite).
  static List<SettingsTab> get shown => values;
}

/// One row of the Supported Games tab.
class SupportedGameRow {
  const SupportedGameRow({required this.game, required this.masterType, required this.installed});
  final GameDef game;
  final String masterType;
  final bool installed;
}

/// One entry in the Master Servers tab game list (either the collective Steam entry or a catalog game).
class MasterGameItem {
  const MasterGameItem({required this.id, required this.name, required this.iconKey, this.def, this.isSteamAll = false});
  final String id;
  final String name;
  final String iconKey;
  final GameDef? def;
  final bool isSteamAll;
}

/// The languages: the shipped files of `<shipped>/lang` and the own ones in `<user>/lang` (13 S60 to S64).
plat.Languages languagesOf(plat.Fs fs, String shippedDir, String userDir) => Lang.files(fs, shippedDir, userDir);

/// At start (13 S64): the shipped language files into `<user>/lang` when missing or older; null when the folder
/// cannot be written (a read-only data folder starts all the same).
Map<String, String>? copyLanguages(plat.Fs fs, String shippedDir, String userDir) {
  try {
    return languagesOf(fs, shippedDir, userDir).ensureUserFiles();
  } on plat.FsError {
    return null;
  }
}

/// UI-free state and persistence controller for the Settings window (spec 13).
class SettingsController extends ChangeNotifier {
  SettingsController({
    required this.ui,
    required this.catalog,
    required this.fs,
    required this.userDir,
    this.shippedDir = '',
    this.library,
    this.store,
    this.saveNow,
    this.checkUpdates,
    this.isLinksRegistered,
    this.onRegisterLinks,
    this.desktop,
    this.queryEnv,
    this.feedAuth,
    this.testSteamKeyFn,
    this.testFeedUrlFn,
    this.testMasterEntryFn,
    this.servers,
    this.saveProblem,
    this.onResetDefaults,
    this.packageManaged = false,
    this.linksManagedExternally = false,
    SettingsTab initialTab = SettingsTab.interfaceTab,
    String masterGame = '',
  }) : _tab = initialTab {
    _languages = _loadLanguages();
    _loadFromSettings();
    _masterGames = _buildMasterGames();
    _gamesOf = catalog.generation;
    // 08 G23c: opened from a game's "Master servers..." at that game
    final want = masterGame.isEmpty ? 'quake3' : masterGame;
    _selectedMaster = _masterGames.firstWhere(
      (g) => g.id == want || g.def?.key == want,
      orElse: () => _masterGames.firstWhere((g) => g.def?.key == 'quake3', orElse: () => _masterGames.first),
    );
    _loadMasterDraft();
    library?.changed.addListener(_libraryChanged);
    servers?.hideFakePlayersTick.addListener(_onHideFakePlayersChanged);
  }

  void _onHideFakePlayersChanged() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// The catalog generation [_masterGames] was built from.
  int _gamesOf = 0;

  /// 13 S19k: the open page follows the library and the game files: games added or removed, installed or not.
  void _libraryChanged() {
    if (_disposed) {
      return;
    }
    if (catalog.generation != _gamesOf) {
      _gamesOf = catalog.generation;
      _masterGames = _buildMasterGames();
      final had = _selectedMaster.id;
      final now = _masterGames.firstWhere((g) => g.id == had, orElse: () => _masterGames.first);
      if (now.id != had || now.def != _selectedMaster.def) {
        _selectedMaster = now;
        if (now.id != had) {
          masterLog.clear();
          _loadMasterDraft();
        }
      }
    }
    notifyListeners();
  }

  final UiSettings ui;
  final Catalog catalog;
  final plat.Fs fs;
  final String userDir;
  final String shippedDir;
  final AppLibrary? library;
  final ProtectedStore? store;
  final VoidCallback? saveNow;
  final Future<String> Function()? checkUpdates;
  final bool Function()? isLinksRegistered;
  final FutureOr<bool> Function(bool enabled)? onRegisterLinks;
  final DesktopPlatform? desktop;
  final QueryEnv? queryEnv;
  final FeedAuth? feedAuth;
  final Future<MasterProbeResult> Function(String key)? testSteamKeyFn;
  final Future<MasterProbeResult> Function(String url)? testFeedUrlFn;
  final Future<MasterProbeResult> Function(GameDef d, MasterSlot slot, String entry)? testMasterEntryFn;

  /// The Servers window's model: refreshed when a Steam Web API key is saved.
  final ServersModel? servers;

  /// Why the last write of settings.json was not kept ('' = it was; 13 S19m), asked after Apply.
  final String Function()? saveProblem;

  /// Optional override for resetting browser storage and in-memory settings to defaults.
  final VoidCallback? onResetDefaults;

  /// True when installed via a package manager or Microsoft Store (disables automatic GitHub self-updates).
  final bool packageManaged;

  /// True when the OS package manifest owns `rehlsw://` protocol registration (disables manual link toggle).
  final bool linksManagedExternally;

  /// Web Lite hook registered at startup to clear `rehlsw:*` browser storage and reset in-memory state.
  static VoidCallback? webResetDefaults;

  /// 13 S19m: the sentence of a held file (S13b) or a refused folder (S6a); '' when [store] took its last write.
  static String problemOf(plat.SettingsStore store) => store.held
      ? 'A data file is in use by another program: changes are not kept.'
      : (store.lastWriteOk ? '' : ServersModel.notKept);

  bool _disposed = false;

  @override
  void dispose() {
    library?.changed.removeListener(_libraryChanged);
    servers?.hideFakePlayersTick.removeListener(_onHideFakePlayersChanged);
    _disposed = true;
    _masterTestSeq++;
    super.dispose();
  }

  plat.Settings get settings => ui.settings;

  SettingsTab _tab;
  SettingsTab get tab => _tab;
  set tab(SettingsTab v) {
    if (_tab != v) {
      _tab = v;
      _clearNote();
      notifyListeners();
    }
  }

  /// Status line at the bottom left of the Settings window (13 S19).
  String note = '';
  bool noteError = false;

  void setNote(String text, {bool error = false}) {
    if (_disposed) {
      return;
    }
    note = text;
    noteError = error;
    notifyListeners();
  }

  void _clearNote() {
    note = '';
    noteError = false;
  }

  late final plat.Languages _langLoader;
  late List<({String key, String name})> _languages;
  List<({String key, String name})> get languages => _languages;

  late String language;
  late String startWindow;
  late bool closeOnLaunch;
  late bool autoUpdates;
  late bool registerLinks;

  static const List<String> startWindowChoices = <String>['Servers', 'Last', 'Games', 'Settings'];

  /// 13 S40a: the shown label of a stored key.
  static String startWindowLabel(String key) => switch (key) {
    'Last' => 'Last used window',
    _ => key,
  };

  String get versionText => appVersion;

  List<({String key, String name})> _loadLanguages() {
    _langLoader = languagesOf(fs, shippedDir, userDir);
    return _langLoader.available();
  }

  void _loadFromSettings() {
    final savedLang = settings.language.isEmpty ? 'English' : settings.language;
    final matchedLang = _languages.where((l) => l.key.toLowerCase() == savedLang.toLowerCase()).firstOrNull;
    language = matchedLang?.key ?? 'English';
    final sw = settings.get('app.startWindow', 'Servers');
    startWindow = startWindowChoices.contains(sw) ? sw : 'Servers';
    closeOnLaunch = settings.getBool('app.closeOnLaunch', false);
    autoUpdates = settings.onUnless0('update.auto');
    registerLinks = linksManagedExternally
        ? true
        : (isLinksRegistered?.call() ?? settings.getBool('links.register', false));
  }

  void setLanguage(String key) {
    language = key;
    // 13 S65: applies at once in every open window; S65d: and is saved with it, so a window closed without Apply
    // never shows another language than the next start
    Lang.load(_langLoader, key);
    ui.setLanguage(key);
    notifyListeners();
  }

  void openLanguageFolder() {
    final dir = plat.joinPath(userDir, 'lang');
    try {
      fs.mkdirs(dir);
    } on Object catch (e) {
      logFailure('Language folder', e);
      setNote('Could not write $dir: ${plainFailure(e, withPath: false)}', error: true);
      return;
    }
    (desktop ?? DesktopPlatform.current).openFolder(dir);
    setNote('Opened language folder.');
  }

  void createLanguageTemplate() {
    final dir = plat.joinPath(userDir, 'lang');
    final dest = plat.joinPath(dir, '_template.txt');
    final body = _langLoader.shipped['_template'] ?? '# reHLSW language template\n@name = My Language\n@version = 1\n';
    try {
      fs.mkdirs(dir);
      fs.writeAtomic(dest, utf8.encode(body));
    } on Object catch (e) {
      logFailure('Language template', e);
      setNote('Could not write $dest: ${plainFailure(e, withPath: false)}', error: true);
      return;
    }
    _languages = _langLoader.available();
    setNote('Created _template.txt in lang folder.');
  }

  /// Skin and theme apply live across every open window (13 S23, S28).
  String get skin => ui.skin;
  String get theme => ui.theme;
  List<String> get skinNames => [for (final s in plat.Skins.all) s.name];
  List<String> get themeNames => ui.themeNames;

  void selectSkin(String s) {
    ui.setSkin(s);
    notifyListeners();
  }

  void selectTheme(String t) {
    ui.setTheme(t);
    notifyListeners();
  }

  int get opacity => ui.opacity;
  void setOpacity(int pct) {
    ui.setOpacity(pct);
    notifyListeners();
  }

  /// Opens a file picker for a `.yml` / `.yaml` theme or Valve `.res` scheme file and imports it into `data/user/themes/`.
  Future<void> importTheme() async {
    final host = desktop ?? DesktopPlatform.current;
    final String? path;
    try {
      path = await host.pickOpenFile(
        'Import theme',
        filter: 'Theme files (*.yml;*.yaml;*.res)\u0000*.yml;*.yaml;*.res\u0000All files\u0000*.*\u0000\u0000',
      );
    } on PickRefused catch (e) {
      if (!_disposed) {
        setNote(e.message, error: true);
      }
      return;
    }
    if (path == null || path.trim().isEmpty) {
      return;
    }
    if (!_disposed) {
      importThemeFromPath(path);
    }
    host.forgetPicked(path);
  }

  /// Backward-compatible alias for [importTheme].
  Future<void> importThemeRes() => importTheme();

  /// Imports a `.yml`, `.yaml`, or `.res` file at [path] into `<userDir>/themes/`, selects it immediately, and updates the status note.
  bool importThemeFromPath(String path, {String? rawContent}) {
    try {
      final scheme = TrackerSchemeRegistry.importThemeFile(fs, userDir, path, rawContent: rawContent);
      ui
        ..setPreviewScheme(null)
        ..notifyThemesChanged()
        ..setTheme(scheme.name);
      saveNow?.call();
      setNote('Imported theme: ${scheme.name}');
      return true;
    } on Object catch (e) {
      logFailure('Theme import', e);
      setNote('Could not import theme.', error: true);
      return false;
    }
  }

  /// Saves [scheme] as a `.yml` file in `<userDir>/themes/`, registers it immediately, and selects it.
  TrackerScheme? saveCustomThemeYaml(TrackerScheme scheme) {
    try {
      final saved = TrackerSchemeRegistry.saveYamlFile(fs, userDir, scheme);
      ui
        ..setPreviewScheme(null)
        ..settings.set('ui.theme.custom', '')
        ..notifyThemesChanged()
        ..setTheme(saved.name);
      saveNow?.call();
      setNote('Saved theme: ${saved.name}');
      return saved;
    } on Object catch (e) {
      logFailure('Theme save', e);
      setNote('Could not save theme.', error: true);
      return null;
    }
  }

  /// Deletes a user-saved `.yml` or `.res` theme from `<userDir>/themes/` and falls back to the skin's default theme if active.
  bool deleteUserTheme(String name) {
    if (!TrackerSchemeRegistry.hasUserScheme(name)) {
      return false;
    }
    try {
      final removed = TrackerSchemeRegistry.deleteUserScheme(fs, userDir, name);
      if (!removed) {
        return false;
      }
      ui.setPreviewScheme(null);
      if (ui.theme == name) {
        final s = plat.Skins.byName(ui.skin);
        final fallback = s == null ? plat.Skins.defaultTheme : plat.Skins.defaultThemeOf(s);
        ui.setTheme(fallback);
      }
      ui.notifyThemesChanged();
      saveNow?.call();
      setNote('Deleted theme: $name');
      return true;
    } on Object catch (e) {
      logFailure('Theme delete', e);
      setNote('Could not delete theme.', error: true);
      return false;
    }
  }

  /// Opens `<userDir>/themes/` in the OS file manager, creating it if missing.
  void openThemesFolder() {
    final dir = plat.joinPath(userDir, 'themes');
    try {
      fs.mkdirs(dir);
    } on Object catch (e) {
      logFailure('Themes folder', e);
      setNote('Could not write $dir: ${plainFailure(e, withPath: false)}', error: true);
      return;
    }
    (desktop ?? DesktopPlatform.current).openFolder(dir);
    setNote('Opened themes folder.');
  }

  ColourValues get colourValues => ui.colourValues;
  String get colourBase => ui.colourBase.name;
  bool get coloursAtBase => ui.coloursAtBase;
  double get colourAccentHue => ColourModel.accentHue(ui.colourValues, ui.colourBase);
  bool get colourDark => ui.colors.isDark;

  void setColourValues(ColourValues v) {
    ui.setColourValues(v);
    notifyListeners();
  }

  void resetColours() {
    ui.resetColours();
    notifyListeners();
  }

  plat.SizePreset get density => ui.preset;
  void selectDensity(plat.SizePreset p) {
    ui.setPreset(p);
    notifyListeners();
  }

  bool get smoothWindows => ui.smoothWindows;
  void setSmoothWindows(bool v) {
    ui.setSmoothWindows(v);
    notifyListeners();
  }

  /// Whether non-WARDOGS Region filter splits `EU` into its 5 sub-regions (`srv.splitEuRegions`, default false).
  bool get splitEuRegions => settings.getBool(GeoService.splitEuRegionsSettingKey, false);

  void setSplitEuRegions(bool enabled) {
    if (splitEuRegions == enabled && settings.ini.containsKey(GeoService.splitEuRegionsSettingKey)) {
      return;
    }
    if (servers != null) {
      servers!.setSplitEuRegions(enabled);
    } else {
      settings.setBool(GeoService.splitEuRegionsSettingKey, enabled);
    }
    if (DebugLog.enabled) {
      DebugLog.log('cfg', 'set key=${GeoService.splitEuRegionsSettingKey} val=$enabled');
    }
    saveNow?.call();
    notifyListeners();
  }

  /// Whether non-WARDOGS Region filter filters by individual country instead of region (`srv.filterByCountry`, default false).
  bool get filterByCountry => settings.getBool(GeoService.filterByCountrySettingKey, false);

  void setFilterByCountry(bool enabled) {
    if (filterByCountry == enabled && settings.ini.containsKey(GeoService.filterByCountrySettingKey)) {
      return;
    }
    if (servers != null) {
      servers!.setFilterByCountry(enabled);
    } else {
      settings.setBool(GeoService.filterByCountrySettingKey, enabled);
    }
    if (DebugLog.enabled) {
      DebugLog.log('cfg', 'set key=${GeoService.filterByCountrySettingKey} val=$enabled');
    }
    saveNow?.call();
    notifyListeners();
  }

  static const List<String> autoRefreshChoices = <String>['0', '30', '60', '120', '300'];

  static String autoRefreshLabel(String value) => switch (value) {
    '30' => '30 s',
    '60' => '60 s',
    '120' => '120 s',
    '300' => '300 s',
    _ => 'Off',
  };

  /// Periodic visible-server auto-refresh interval (`srv.autoRefreshSeconds`, 60 s by default).
  String get autoRefreshSeconds => '${plat.parseAutoRefreshSeconds(settings.ini['srv.autoRefreshSeconds'])}';

  String _lastNonZeroAutoRefresh = '${plat.defaultAutoRefreshSeconds}';

  void setAutoRefreshSeconds(String value) {
    final trimmed = value.trim();
    final parsed = int.tryParse(trimmed);
    final clamped = (parsed != null && parsed > 0 && parsed < 30) ? '30' : trimmed;
    final next = autoRefreshChoices.contains(clamped) ? clamped : '0';
    if (next != '0') {
      _lastNonZeroAutoRefresh = next;
    }
    if (autoRefreshSeconds == next && settings.ini.containsKey('srv.autoRefreshSeconds')) {
      return;
    }
    final secs = int.tryParse(next) ?? 0;
    if (servers != null) {
      servers!.setAutoRefreshSeconds(secs);
    } else {
      settings.set('srv.autoRefreshSeconds', next);
    }
    saveNow?.call();
    notifyListeners();
  }

  void setAutoRefreshEnabled(bool enabled) {
    if (!enabled) {
      final cur = autoRefreshSeconds;
      if (cur != '0') {
        _lastNonZeroAutoRefresh = cur;
      }
      setAutoRefreshSeconds('0');
      return;
    }
    setAutoRefreshSeconds(_lastNonZeroAutoRefresh);
  }

  /// Whether switching games resets all server list filters to defaults (`srv.resetFiltersOnGameSwitch`, default false).
  bool get resetFiltersOnGameSwitch => settings.getBool(ServersModel.resetFiltersOnGameSwitchKey, false);

  void setResetFiltersOnGameSwitch(bool enabled) {
    if (resetFiltersOnGameSwitch == enabled && settings.ini.containsKey(ServersModel.resetFiltersOnGameSwitchKey)) {
      return;
    }
    if (servers != null) {
      servers!.setResetFiltersOnGameSwitch(enabled);
    } else {
      settings.setBool(ServersModel.resetFiltersOnGameSwitchKey, enabled);
    }
    if (DebugLog.enabled) {
      DebugLog.log('cfg', 'set key=${ServersModel.resetFiltersOnGameSwitchKey} val=$enabled');
    }
    saveNow?.call();
    notifyListeners();
  }

  /// Whether fake/spoofed players are hidden across the list, details, and preview (`srv.hideFakePlayers`, default true).
  bool get hideFakePlayers => settings.getBool(ServersModel.hideFakePlayersKey, true);

  void setHideFakePlayers(bool enabled) {
    if (hideFakePlayers == enabled && settings.ini.containsKey(ServersModel.hideFakePlayersKey)) {
      return;
    }
    if (servers != null) {
      servers!.setHideFakePlayers(enabled);
    } else {
      settings.setBool(ServersModel.hideFakePlayersKey, enabled);
      ListRow.setHideFakePlayersGlobal(enabled);
    }
    if (DebugLog.enabled) {
      DebugLog.log('cfg', 'set key=${ServersModel.hideFakePlayersKey} val=$enabled');
    }
    saveNow?.call();
    notifyListeners();
  }

  void setStartWindow(String v) {
    final next = startWindowChoices.contains(v) ? v : 'Servers';
    if (startWindow == next && settings.get('app.startWindow') == next) {
      return;
    }
    startWindow = next;
    settings.set('app.startWindow', next);
    if (DebugLog.enabled) {
      DebugLog.log('cfg', 'set key=app.startWindow val=$next');
    }
    saveNow?.call();
    notifyListeners();
  }

  void setCloseOnLaunch(bool v) {
    if (closeOnLaunch == v && settings.getBool('app.closeOnLaunch', false) == v) {
      return;
    }
    closeOnLaunch = v;
    settings.setBool('app.closeOnLaunch', v);
    if (DebugLog.enabled) {
      DebugLog.log('cfg', 'set key=app.closeOnLaunch val=$v');
    }
    saveNow?.call();
    notifyListeners();
  }

  void setAutoUpdates(bool v) {
    if (packageManaged) {
      return;
    }
    if (autoUpdates == v && settings.onUnless0('update.auto') == v) {
      return;
    }
    autoUpdates = v;
    settings.setBool('update.auto', v);
    if (DebugLog.enabled) {
      DebugLog.log('cfg', 'set key=update.auto val=$v');
    }
    saveNow?.call();
    notifyListeners();
  }

  int _linksSeq = 0;

  Future<void> setRegisterLinks(bool v) async {
    if (linksManagedExternally) {
      return;
    }
    if (registerLinks == v && settings.getBool('links.register', false) == v) {
      return;
    }
    final seq = ++_linksSeq;
    final hook = onRegisterLinks;
    var ok = true;
    if (hook != null) {
      try {
        ok = await withExplicitDeepLink(() => hook(v));
      } on Object {
        ok = false;
      }
    }
    if (_disposed || seq != _linksSeq) {
      return;
    }
    if (!ok) {
      final actual = v ? false : (isLinksRegistered?.call() ?? registerLinks);
      registerLinks = actual;
      settings.setBool('links.register', actual);
      saveNow?.call();
      setNote(
        v ? 'Could not register rehlsw:// links.' : 'Could not unregister rehlsw:// links.',
        error: true,
      );
      return;
    }
    registerLinks = v;
    settings.setBool('links.register', v);
    if (DebugLog.enabled) {
      DebugLog.log('cfg', 'set key=links.register val=$v');
    }
    saveNow?.call();
    notifyListeners();
  }

  bool checkingUpdates = false;
  Future<void> runUpdateCheck() async {
    if (checkingUpdates) {
      return;
    }
    checkingUpdates = true;
    setNote('Checking for updates...');
    try {
      final msg = checkUpdates == null ? 'No update server configured.' : await checkUpdates!();
      if (_disposed) {
        return;
      }
      setNote(msg);
    } catch (_) {
      if (_disposed) {
        return;
      }
      setNote('Update check failed.', error: true);
    } finally {
      checkingUpdates = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Writes Interface draft settings immediately (13 S11, S19).
  void apply() {
    settings.language = language;
    settings.set('app.startWindow', startWindow);
    settings.setBool('app.closeOnLaunch', closeOnLaunch);
    settings.setBool('update.auto', autoUpdates);
    settings.setBool('links.register', registerLinks);
    saveNow?.call();
    final problem = saveProblem?.call() ?? '';
    setNote(problem.isEmpty ? 'Settings saved.' : problem, error: problem.isNotEmpty);
  }

  /// Clears browser settings and saved lists (Web Lite) and resets in-memory settings cleanly to defaults.
  void resetToDefaults() {
    final customReset = onResetDefaults ?? webResetDefaults;
    if (customReset != null) {
      customReset();
    } else {
      fs.deleteDir(userDir);
      settings
        ..font = plat.ChatFonts.defaultName
        ..hideTrayNotice = false
        ..zoomStep = 0
        ..language = 'English'
        ..installRoot = ''
        ..ini.clear();
      Lang.load(_langLoader, 'English');
      GeoService.instance.setEnabled(true);
      TrackerSchemeRegistry.loadUserDir(fs, userDir);
      ui
        ..setPreviewScheme(null)
        ..notifyThemesChanged();
      servers?.syncGeoSettings(persist: false);
      if (servers != null) {
        servers!.syncHideFakePlayers(persist: false);
      } else {
        ListRow.setHideFakePlayersGlobal(true);
      }
    }
    _lastCustomFeedUrl = '';
    _loadFromSettings();
    _loadMasterDraft();
    setNote('Settings reset to defaults.');
  }

  static const String steamApiKeyUrl = 'https://steamcommunity.com/dev/apikey';

  late List<MasterGameItem> _masterGames;
  late MasterGameItem _selectedMaster;
  String masterFilter = '';
  String masterEditText = '';
  String steamKeyText = '';
  bool steamKeySessionOnly = false;
  String feedUrlText = '';
  String _lastCustomFeedUrl = '';
  final List<String> masterLog = <String>[];
  bool testingMasters = false;
  int _masterTestSeq = 0;

  bool get isSteamGame => _selectedMaster.isSteamAll || (_selectedMaster.def?.onlineSource.startsWith('valve:') ?? false);

  /// Whether the shared remote fake-server banlist is enabled (`masters.remoteBanlist`, default true).
  bool get remoteBanlist => settings.getBool('masters.remoteBanlist', true);

  /// Number of locally saved fake-server bans (observer + manual).
  int get localBanCount => servers?.net.bans?.count ?? 0;

  /// Number of loaded shared remote fake-server bans.
  int get remoteBanCount => servers?.net.bans?.remoteCount ?? 0;

  /// Default feed URL for the current platform (same-origin `/api/v1` on Web, hosted edge on Desktop).
  String get defaultFeedUrl => kIsWeb ? webDefaultFeedUrl() : defaultSteamFeedUrl;

  /// True when the built-in feed is active on this build (always true on Web; requires signed feed credentials on Desktop).
  bool get hasBuiltInFeed =>
      kIsWeb ? feedUrlOf(defaultFeedUrl).isNotEmpty : hasEffectiveDesktopFeedUrl(defaultFeedUrl, auth: feedAuth);

  /// True when the built-in static feed URL is active (no custom override and not disabled).
  bool get usingDefaultFeed => feedUrlText.trim().isEmpty && hasBuiltInFeed;

  /// True when the user explicitly disabled the built-in static feed (`off` or `none`).
  bool get feedDisabled => isFeedDisabled(feedUrlText);

  /// True when the built-in or custom Steam server feed is enabled.
  bool get feedEnabled => !feedDisabled;

  /// Text shown in the Feed URL input field (never displays magic `'off'` when disabled).
  String get feedUrlFieldText => feedDisabled ? _lastCustomFeedUrl : feedUrlText;

  /// Enables or disables the Steam server feed, storing `'off'` in `settings.json` when disabled.
  void setFeedEnabled(bool enabled, {String? customUrl}) {
    if (feedEnabled == enabled) {
      return;
    }
    if (!enabled) {
      final typed = (customUrl ?? feedUrlText).trim();
      if (typed.isNotEmpty && !isFeedDisabled(typed)) {
        _lastCustomFeedUrl = typed;
      }
      feedUrlText = 'off';
      settings.set('masters.feedUrl', 'off');
      saveNow?.call();
      if (servers != null) {
        if (remoteBanlist) {
          servers!.net.setRemoteBanlistEnabled(false);
          servers!.rejudgeInternet();
        }
        unawaited(
          servers!.net.refreshFeedIndex(force: true).then((changed) {
            if (changed) {
              servers!.touched();
            }
          }).catchError((Object _) {}),
        );
      }
    } else {
      final restored = normalizeFeedUrl(_lastCustomFeedUrl) ?? '';
      feedUrlText = restored;
      settings.set('masters.feedUrl', restored);
      saveNow?.call();
      if (servers != null) {
        if (remoteBanlist) {
          servers!.net.setRemoteBanlistEnabled(true);
          unawaited(
            servers!.net.refreshRemoteBanlist(force: true).then((changed) {
              if (_disposed) return;
              if (changed) {
                servers!.rejudgeInternet();
              }
              notifyListeners();
            }).catchError((Object _) {}),
          );
        }
        unawaited(
          servers!.net.refreshFeedIndex(force: true).then((changed) {
            if (changed) {
              servers!.touched();
            }
          }).catchError((Object _) {}),
        );
      }
    }
    notifyListeners();
  }

  /// Toggles the shared remote fake-server banlist, persists immediately, and updates active lists.
  void setRemoteBanlist(bool enabled) {
    if (remoteBanlist == enabled && settings.ini.containsKey('masters.remoteBanlist')) {
      return;
    }
    settings.setBool('masters.remoteBanlist', enabled);
    saveNow?.call();
    final srv = servers;
    if (srv != null) {
      srv.net.setRemoteBanlistEnabled(enabled);
      srv.rejudgeInternet();
      if (enabled) {
        unawaited(
          srv.net.refreshRemoteBanlist(force: true).then((changed) {
            if (_disposed) return;
            if (changed) {
              srv.rejudgeInternet();
            }
            notifyListeners();
          }).catchError((Object _) {}),
        );
      }
    }
    notifyListeners();
  }

  /// 13 S19c: Delete game: the chosen game's block out of games_user.yml (01 rule 46); only games the user added.
  void deleteUserGame() {
    final d = _selectedMaster.def;
    if (d == null) {
      setNote('Choose a game first.', error: true);
      return;
    }
    // 08 G57a: an own game goes as by Remove game (template, client file, icon, library entries, every trace)
    final lib = library;
    if (lib != null) {
      final flow = AddGameFlow(
        AddGameSys(lib: lib, dataDir: lib.lib.folder, shippedKeys: AddGameHooks.shippedKeys?.call() ?? const <String>{}, gamesDir: gamesDir.isEmpty ? userDir : gamesDir, reload: reloadGames),
      );
      if (flow.sys.isOwn(d.key)) {
        final r = flow.remove(d.key);
        if (r == null) {
          _gameGone(d);
        }
        setNote(r ?? '${d.name} deleted. The lists follow after a restart.', error: r != null);
        return;
      }
    }
    final path = _gamesFile;
    final b = fs.read(path, max: 4 * 1024 * 1024);
    final rest = b == null ? null : removeGameText(utf8.decode(b, allowMalformed: true), d.key);
    if (rest == null) {
      setNote('Only games you added yourself can be deleted.', error: true);
      return;
    }
    try {
      fs.writeAtomic(path, utf8.encode(rest));
    } on Object catch (e) {
      logFailure('games_user.yml write', e);
      setNote('games_user.yml could not be written: ${plainFailure(e)}', error: true);
      return;
    }
    // the game files are read again at once (01 rule 11c)
    reloadGames?.call();
    _gameGone(d);
    setNote('${d.name} deleted. The lists follow after a restart.');
  }

  /// The page's game list after Delete game: a game the catalog no longer has leaves it.
  void _gameGone(GameDef d) {
    if (catalog.byKey(d.key) != null) {
      return;
    }
    _masterGames = _buildMasterGames();
    _selectedMaster = _masterGames.first;
    _loadMasterDraft();
  }

  void openSteamApiKeyPage() {
    (desktop ?? DesktopPlatform.current).openHttpsUrl(steamApiKeyUrl);
  }

  List<MasterGameItem> _buildMasterGames() {
    final items = <MasterGameItem>[
      // a browser asks no master server: the feed alone
      for (final g in catalog.games)
        if (hostHasDesktop && isListedGame(g)) MasterGameItem(id: g.key, name: g.name, iconKey: g.key, def: g),
    ];
    items.sort((a, b) => compareGameNames(a.name, b.name));
    return <MasterGameItem>[
      const MasterGameItem(id: 'steam:all', name: 'Steam (all Steam games)', iconKey: '', isSteamAll: true),
      ...items,
    ];
  }

  List<MasterGameItem> get filteredMasterGames {
    final f = masterFilter.trim().toLowerCase();
    if (f.isEmpty) {
      return _masterGames;
    }
    return [for (final g in _masterGames) if (g.name.toLowerCase().contains(f)) g];
  }

  MasterGameItem get selectedMaster => _selectedMaster;

  /// The slot of the chosen game when the scans ask it (03 rule 61a); null: nothing to edit (the Steam entry, web lists,
  /// a game without a list of its own).
  MasterSlot? get selectedMasterSlot {
    final d = _selectedMaster.def;
    final slot = d == null ? null : slotFor(catalog, d);
    if (slot == null) {
      return null;
    }
    final kind = d!.onlineSource.split(':').first;
    if (scanSlot(kind, d.key) == slot.id) {
      return slot;
    }
    // 03 rule 63a: the own slot of a game without a built-in list (a GameSpy game needs its game key)
    final gs = d.family == 'gs1' || d.family == 'gs3';
    return (kind.isEmpty || kind == 'steam') && slot.id == 'game:${d.key}' && (!gs || userGameKey(catalog, d.key).isNotEmpty) ? slot : null;
  }

  /// The folder of games_user.yml: the data folder, set at start ('' = [userDir]: tests).
  static String gamesDir = '';

  /// The game files read again after a write of this page (01 rule 11c), set at start: the next scan asks the saved
  /// master servers. Without it the program's own look every 3 s does.
  static void Function()? reloadGames;

  String get _gamesFile => plat.joinPath(gamesDir.isEmpty ? userDir : gamesDir, 'games_user.yml');

  /// Slots written by this window: shown before the catalog was read again.
  final Map<String, List<String>> _savedSlots = <String, List<String>>{};

  /// The user's entries of [slot] (03 rule 62: checked, at most 20); empty: the built-in list is asked.
  List<String> _ownEntries(MasterSlot slot) => _savedSlots[slot.id] ?? cleanMasterEntries(catalog.userMasters[slot.id] ?? const <String>[]);

  static String _shown(Iterable<String> entries) => entries.map(masterShow).join(', ');

  void setMasterFilter(String v) {
    masterFilter = v;
    notifyListeners();
  }

  void selectMasterGame(MasterGameItem item) {
    if (_selectedMaster.id == item.id) {
      return;
    }
    _masterTestSeq++;
    testingMasters = false;
    _selectedMaster = item;
    masterLog.clear();
    _loadMasterDraft();
    notifyListeners();
  }

  /// Selects a master entry by [key] (`steam:all` or a catalog game key), clearing [masterFilter] when hidden by it.
  bool selectMasterByKey(String key) {
    final match = key == 'steam:all'
        ? _masterGames.where((g) => g.isSteamAll).firstOrNull
        : _masterGames.where((g) => g.def?.key == key).firstOrNull;
    if (match == null) {
      return false;
    }
    final cleared = masterFilter.isNotEmpty && !filteredMasterGames.any((g) => g.id == match.id);
    if (cleared) {
      masterFilter = '';
    }
    if (_selectedMaster.id == match.id) {
      if (cleared) {
        notifyListeners();
      }
      return true;
    }
    selectMasterGame(match);
    return true;
  }

  void _loadMasterDraft() {
    if (_selectedMaster.isSteamAll) {
      final diskKey = steamKeyOf(store?.read('steam.key'));
      if (SteamKeySession.sessionOnly) {
        steamKeySessionOnly = true;
        steamKeyText = SteamKeySession.sessionKey;
      } else {
        steamKeySessionOnly = false;
        steamKeyText = diskKey;
        SteamKeySession.registerKey(diskKey);
      }
      feedUrlText = settings.get('masters.feedUrl');
      if (kIsWeb && isLegacyOfficialFeedUrl(feedUrlText)) {
        feedUrlText = '';
      }
      if (!isFeedDisabled(feedUrlText)) {
        _lastCustomFeedUrl = feedUrlText.trim();
      }
      masterEditText = '';
      return;
    }
    final slot = selectedMasterSlot;
    if (slot == null) {
      masterEditText = '';
      return;
    }
    final own = _ownEntries(slot);
    masterEditText = _shown(own.isNotEmpty ? own : slot.defaults);
  }

  /// Toggles session-only mode for the Steam Web API key (kept in RAM only, never saved to disk).
  void setSteamKeySessionOnly(bool enabled, {String? currentText}) {
    if (steamKeySessionOnly == enabled && SteamKeySession.sessionOnly == enabled) {
      return;
    }
    steamKeySessionOnly = enabled;
    if (enabled) {
      final typed = steamKeyOf(currentText);
      final active = typed.isNotEmpty ? typed : steamKeyOf(steamKeyText);
      store?.remove('steam.key');
      SteamKeySession.setSessionOnly(true, key: active);
      steamKeyText = active;
      if (active.isNotEmpty) {
        const msg = 'Steam Web API key kept in memory for this session only.';
        masterLog
          ..clear()
          ..add(msg);
        setNote(msg);
        return;
      }
    } else {
      SteamKeySession.setSessionOnly(false);
    }
    notifyListeners();
  }

  /// Clears the Steam Web API key from both RAM and disk storage.
  void clearSteamKey() {
    store?.remove('steam.key');
    if (steamKeySessionOnly) {
      SteamKeySession.setSessionOnly(true, key: '');
    } else {
      SteamKeySession.clearSession();
    }
    steamKeyText = '';
    const msg = 'Steam Web API key cleared.';
    masterLog
      ..clear()
      ..add(msg);
    setNote(msg);
  }

  String get masterProtocolNote {
    if (_selectedMaster.isSteamAll) {
      if (!hasBuiltInFeed && !feedDisabled && feedUrlText.trim().isEmpty) {
        return 'Built-in feed is unavailable in self-builds. Add a Steam Web API key or custom feed URL.';
      }
      return 'Built-in feed active for Steam server lists. An own Steam Web API key is optional for direct live Valve queries.';
    }
    final slot = selectedMasterSlot;
    if (slot == null) {
      return _selectedMaster.def?.onlineSource.isEmpty ?? false ? 'This game has no master server list.' : 'This game uses a built-in web list or Steam Web API.';
    }
    final port = slot.defaultPort > 0 ? ', default port ${slot.defaultPort}' : '';
    return 'Protocol: ${masterTypeOf(_selectedMaster.def!)} (${slot.transport}$port)';
  }

  void applyMasters(String raw, {String? feedUrl}) {
    if (_selectedMaster.isSteamAll) {
      final k = raw.trim();
      if (k.isNotEmpty && !RegExp(r'^[A-Fa-f0-9]{32}$').hasMatch(k)) {
        setNote('Steam Web API key must be 32 hex characters.', error: true);
        return;
      }
      String? normFeed;
      if (feedUrl != null) {
        final rawFeed = feedUrl.trim();
        if (rawFeed.isEmpty) {
          normFeed = '';
        } else if (isFeedDisabled(rawFeed)) {
          normFeed = rawFeed.toLowerCase();
        } else {
          normFeed = normalizeFeedUrl(rawFeed);
          if (normFeed == null) {
            setNote('Feed URL must be a valid https:// address.', error: true);
            return;
          }
        }
      }
      final prevKey = steamKeyText;
      final prevFeed = settings.get('masters.feedUrl');
      if (steamKeySessionOnly) {
        store?.remove('steam.key');
        SteamKeySession.setSessionOnly(true, key: k);
      } else {
        SteamKeySession.clearSession();
        if (store != null) {
          if (k.isEmpty) {
            store!.remove('steam.key');
          } else if (!store!.write('steam.key', k)) {
            setNote('Steam Web API key could not be saved.', error: true);
            return;
          }
        }
        SteamKeySession.registerKey(k);
      }
      steamKeyText = k;
      var feedChanged = false;
      if (normFeed != null) {
        feedChanged = normFeed != prevFeed;
        if (feedChanged) {
          settings.set('masters.feedUrl', normFeed);
          saveNow?.call();
          if (servers != null) {
            if (remoteBanlist) {
              if (isFeedDisabled(normFeed)) {
                servers!.net.setRemoteBanlistEnabled(false);
                servers!.rejudgeInternet();
              } else {
                unawaited(
                  servers!.net.refreshRemoteBanlist(force: true).then((changed) {
                    if (_disposed) return;
                    if (changed) {
                      servers!.rejudgeInternet();
                    }
                    notifyListeners();
                  }).catchError((Object _) {}),
                );
              }
            }
            unawaited(
              servers!.net.refreshFeedIndex(force: true).then((changed) {
                if (changed) {
                  servers!.touched();
                }
              }).catchError((Object _) {}),
            );
          }
        }
        feedUrlText = normFeed;
        if (!isFeedDisabled(normFeed)) {
          _lastCustomFeedUrl = normFeed;
        }
      }
      final keyChanged = k != prevKey;
      final String msg;
      if ((feedChanged || !hostHasDesktop) && !keyChanged && k.isEmpty) {
        msg = (normFeed ?? '').isEmpty ? 'Feed URL cleared.' : 'Feed URL saved.';
      } else if (k.isEmpty) {
        msg = 'Steam Web API key cleared.';
      } else if (steamKeySessionOnly) {
        msg = 'Steam Web API key kept in memory for this session only.';
      } else {
        msg = 'Steam Web API key saved.';
      }
      masterLog
        ..clear()
        ..add(msg);
      setNote(msg);
      // Auto-rescan the current Steam game immediately after saving a key or feed URL.
      final activeFeed = kIsWeb ? webFeedUrlFrom(normFeed) : feedUrlFrom(null, normFeed);
      final hasActiveFeed = kIsWeb ? activeFeed.isNotEmpty : hasEffectiveDesktopFeedUrl(activeFeed, auth: feedAuth);
      final hasSourceNow = k.isNotEmpty || (feedChanged && hasActiveFeed);
      if (hasSourceNow && servers != null && servers!.tab == ServersTab.internet && servers!.game.isNotEmpty) {
        final cur = catalog.byName(ServersModel.realOf(servers!.game).$1);
        if (cur != null && cur.onlineSource.startsWith('valve:')) {
          unawaited(servers!.refreshAll());
        }
      }
      return;
    }
    final slot = selectedMasterSlot;
    if (slot == null) {
      setNote('Master list for this game is not editable.', error: true);
      return;
    }
    // 03 rule 62: every entry is a host with an optional port (and protocol), 20 at most; one bad entry and nothing is saved
    final typed = [for (final p in raw.split(RegExp(r'[,\r\n]+'))) if (p.trim().isNotEmpty) p.trim()];
    if (typed.length > maxMasterEntries) {
      setNote('At most $maxMasterEntries master servers.', error: true);
      return;
    }
    // only a Quake 3 list is asked with a protocol (03 rule 63)
    final def = _selectedMaster.def;
    final own = slot.id.startsWith('game:') && (def == null || def.family == 'q3' || def.onlineSource.startsWith('dp:'));
    for (final e in typed) {
      final ok = cleanMasterEntries(<String>[e]);
      // a game's own list is asked with its protocol (03 rule 14): host:port/protocol
      if (ok.isEmpty || (own && ok.single.split('/').length != 3)) {
        setNote('"${e.length > 60 ? '${e.substring(0, 60)}...' : e}" is not a master server address.', error: true);
        return;
      }
    }
    final entries = cleanMasterEntries(typed);
    final builtIn = cleanMasterEntries(slot.defaults);
    final same = entries.length == builtIn.length && <String>{for (final e in entries) e.toLowerCase()}.containsAll(<String>[for (final e in builtIn) e.toLowerCase()]);
    if (!_writeSlot(slot, entries.isEmpty || same ? const <String>[] : entries)) {
      return;
    }
    setNote('Master servers saved for ${_selectedMaster.name}.');
  }

  /// 03 rule 61: the slot's list in `masters:` of games_user.yml (every other line stays); empty takes it out, so the
  /// built-in list is asked again. False with a note when the file has a problem or cannot be written.
  bool _writeSlot(MasterSlot slot, List<String> entries) {
    final path = _gamesFile;
    final b = fs.read(path, max: 4 * 1024 * 1024);
    if (b == null && (fs.size(path) ?? 0) > 0) {
      setNote('games_user.yml could not be read.', error: true);
      return false;
    }
    final before = b == null ? '' : utf8.decode(b, allowMalformed: true);
    String? after;
    if (entries.isEmpty) {
      after = removeNestedBlock(before, const <String>['masters'], slot.id);
    } else {
      final block = StringBuffer('  ${slot.id}:\n');
      for (final e in entries) {
        block.write('    - ${masterShow(e)}\n');
      }
      final r = upsertNestedBlock(before, const <String>['masters'], slot.id, '$block');
      if (r.text == null) {
        setNote(r.error ?? 'games_user.yml has a problem.', error: true);
        return false;
      }
      after = r.text;
    }
    if (after != null && after != before) {
      try {
        fs.mkdirs(plat.parentOf(path));
        fs.writeAtomic(path, utf8.encode(after));
      } on Object catch (e) {
        logFailure('games_user.yml write', e);
        setNote('games_user.yml could not be written: ${plainFailure(e)}', error: true);
        return false;
      }
      reloadGames?.call();
    }
    _savedSlots[slot.id] = entries;
    masterEditText = _shown(entries.isNotEmpty ? entries : slot.defaults);
    return true;
  }

  void resetMastersToDefault() {
    final slot = selectedMasterSlot;
    if (slot == null) {
      return;
    }
    if (_writeSlot(slot, const <String>[])) {
      setNote('Restored default master servers.');
    }
  }

  Future<void> testMasters(String raw, {String? feedUrl}) async {
    final seq = ++_masterTestSeq;
    testingMasters = true;
    masterLog.clear();
    notifyListeners();

    bool active() => !_disposed && seq == _masterTestSeq;

    Future<MasterProbeResult> runSteam(String key) {
      if (testSteamKeyFn != null) {
        return testSteamKeyFn!(key);
      }
      final env = queryEnv;
      if (env == null) {
        return Future<MasterProbeResult>.value(
          const MasterProbeResult(
            master: 'api.steampowered.com',
            ip: '',
            port: 443,
            ok: false,
            count: 0,
            ms: 0,
            note: 'Live network is not available.',
            showCount: false,
          ),
        );
      }
      return testSteamApiKey(env, key);
    }

    Future<MasterProbeResult> runFeed(String url) {
      if (testFeedUrlFn != null) {
        return testFeedUrlFn!(url);
      }
      final env = queryEnv;
      if (env == null) {
        return Future<MasterProbeResult>.value(
          const MasterProbeResult(
            master: 'Feed URL',
            ip: '',
            port: 443,
            ok: false,
            count: 0,
            ms: 0,
            note: 'Live network is not available.',
            showCount: false,
          ),
        );
      }
      return testStaticFeed(env, url, auth: feedAuth ?? (hostHasDesktop ? appFeedAuth : null));
    }

    Future<MasterProbeResult> runEntry(GameDef d, MasterSlot slot, String entry) {
      if (testMasterEntryFn != null) {
        return testMasterEntryFn!(d, slot, entry);
      }
      final env = queryEnv;
      if (env == null) {
        final t = parseMasterTarget(entry, slot.defaultPort);
        return Future<MasterProbeResult>.value(
          MasterProbeResult(
            master: t.display,
            ip: '',
            port: t.port,
            ok: false,
            count: 0,
            ms: 0,
            note: 'Live network is not available.',
          ),
        );
      }
      return testMasterEntry(env, d, slot, entry);
    }

    try {
      if (_selectedMaster.isSteamAll) {
        final k = raw.trim();
        final typedFeed = (feedUrl ?? feedUrlText).trim();
        final effectiveFeed = isFeedDisabled(typedFeed)
            ? ''
            : (typedFeed.isNotEmpty
                ? (kIsWeb ? webFeedUrlFrom(typedFeed) : typedFeed)
                : (hasBuiltInFeed ? feedUrlOf(defaultFeedUrl) : ''));
        if (k.isEmpty && effectiveFeed.isEmpty) {
          masterLog.add(
            !hasBuiltInFeed && !isFeedDisabled(typedFeed) && typedFeed.isEmpty
                ? 'Built-in feed is unavailable in self-builds. Add a Steam Web API key or custom feed URL.'
                : 'No Steam Web API key entered.',
          );
          return;
        }
        if (k.isNotEmpty) {
          masterLog.add('Testing Steam Web API key against api.steampowered.com...');
          notifyListeners();
          final r = await runSteam(k);
          if (!active()) {
            return;
          }
          masterLog.add(r.formatLine());
        }
        if (effectiveFeed.isNotEmpty) {
          masterLog.add(typedFeed.isEmpty ? 'Testing built-in feed...' : 'Testing feed URL...');
          notifyListeners();
          final r = await runFeed(effectiveFeed);
          if (!active()) {
            return;
          }
          masterLog.add(r.formatLine());
        }
        return;
      }

      // 03 rule 63a: a GameSpy game without a built-in list is asked with the user's game key
      final picked = _selectedMaster.def;
      final def = picked?.copyWith(onlineSource: scanSource(catalog, picked));
      final slot = selectedMasterSlot;
      masterLog.add('Game: ${_selectedMaster.name}');
      if (def == null || slot == null) {
        // a game without a list: the note says it all
        masterLog.add(def != null && def.onlineSource.isEmpty ? masterProtocolNote : '$masterProtocolNote - no editable master server list.');
        final env = queryEnv;
        if (def != null && env != null) {
          final hosts = sourceHosts(def.onlineSource);
          for (final h in hosts) {
            if (!active()) {
              return;
            }
            masterLog.add('  resolving $h...');
            notifyListeners();
            final t0 = env.clock.nowMs();
            final ip = await env.net.resolve(h, 4000);
            if (!active()) {
              return;
            }
            final ms = env.clock.nowMs() - t0;
            masterLog.add(ip != null ? '[OK]    $h ($ip): DNS resolved, $ms ms' : '[FAIL]  $h: DNS lookup failed, $ms ms');
            notifyListeners();
          }
        }
        return;
      }

      // 03 rule 62: only what is a master server address is asked; anything else is named and goes nowhere
      final typed = [for (final p in raw.split(RegExp(r'[,\r\n]+'))) if (p.trim().isNotEmpty) p.trim()];
      for (final e in typed.take(maxMasterEntries)) {
        if (cleanMasterEntries(<String>[e]).isEmpty) {
          masterLog.add('[FAIL]  "${e.length > 60 ? '${e.substring(0, 60)}...' : e}": not a master server address');
        }
      }
      var entries = cleanMasterEntries(typed);
      if (entries.isEmpty && typed.isEmpty) {
        entries = cleanMasterEntries(slot.defaults);
      }
      if (entries.isEmpty) {
        if (typed.isEmpty) {
          masterLog.add('No master server entered yet. Type one above, then test.');
        }
        return;
      }

      masterLog.add('Testing ${counted(entries.length, 'master server')} (${masterTypeOf(def)}, ${slot.transport})...');
      notifyListeners();

      final savedSteamKey = SteamKeySession.resolve(saved: store?.read('steam.key'));
      if (def.onlineSource.startsWith('valve:') && savedSteamKey.isNotEmpty) {
        masterLog.add('  asking Steam Web API (saved key)...');
        notifyListeners();
        final sr = await runSteam(savedSteamKey);
        if (!active()) {
          return;
        }
        masterLog.add(sr.formatLine());
        notifyListeners();
      }

      var okCount = 0;
      for (final entry in entries) {
        if (!active()) {
          return;
        }
        final disp = parseMasterTarget(entry, slot.defaultPort).display;
        masterLog.add('  asking $disp...');
        notifyListeners();
        final r = await runEntry(def, slot, entry);
        if (!active()) {
          return;
        }
        if (r.ok) {
          okCount++;
        }
        masterLog.add(r.formatLine());
        notifyListeners();
      }
      masterLog.add('$okCount of ${counted(entries.length, 'master server')} answered.');
    } finally {
      if (active()) {
        testingMasters = false;
        notifyListeners();
      }
    }
  }

  String supportedFilter = '';
  int supportedSortCol = 0; // 0: Game, 1: Master server type, 2: Installed
  bool supportedSortAsc = true;
  String? selectedSupportedKey;

  void setSupportedFilter(String v) {
    supportedFilter = v;
    notifyListeners();
  }

  void selectSupported(String key) {
    selectedSupportedKey = key;
    notifyListeners();
  }

  void sortSupported(int col) {
    if (supportedSortCol == col) {
      supportedSortAsc = !supportedSortAsc;
    } else {
      supportedSortCol = col;
      supportedSortAsc = true;
    }
    notifyListeners();
  }

  List<SupportedGameRow> get supportedGames {
    final inst = library?.installed ?? const <String>{};
    final f = supportedFilter.trim().toLowerCase();
    final rows = <SupportedGameRow>[
      for (final g in catalog.games)
        if (isListedGame(g) && (f.isEmpty || g.name.toLowerCase().contains(f) || masterTypeOf(g).toLowerCase().contains(f)))
          SupportedGameRow(game: g, masterType: masterTypeOf(g), installed: inst.contains(g.name)),
    ];
    rows.sort((a, b) {
      int c = switch (supportedSortCol) {
        1 => a.masterType.toLowerCase().compareTo(b.masterType.toLowerCase()),
        2 => (b.installed ? 1 : 0).compareTo(a.installed ? 1 : 0),
        _ => compareGameNames(a.game.name, b.game.name),
      };
      if (c == 0) {
        c = compareGameNames(a.game.name, b.game.name);
      }
      return supportedSortAsc ? c : -c;
    });
    return rows;
  }

  /// 08 G12a: in steps, the note says it looks; a second click joins the running search.
  Future<int> findInstalledGames() async {
    final lib = library;
    if (lib == null) {
      setNote('Library is not available.', error: true);
      return 0;
    }
    setNote('Looking for installed games ...');
    final n = await lib.findInstalledAsync();
    if (_disposed) {
      return n;
    }
    setNote(n > 0 ? '${counted(n, 'installed game')} found.' : 'No new installed games found.');
    return n;
  }

  /// Human-readable master server type for the Supported Games table and Master Servers protocol hint.
  static String masterTypeOf(GameDef d) {
    final kind = d.onlineSource.split(':').first;
    return switch (kind) {
      'won2' => 'WON2',
      'valve' || 'steam' => 'Steam',
      'dpmaster' || 'dp' => 'Quake 3',
      'gs1' || 'gsm' => 'GameSpy',
      'ut2k4' => 'Unreal',
      'qwm' => 'QuakeWorld',
      'q2m' => 'Quake 2',
      'd3m' => 'Doom 3',
      'zanm' => 'Zandronum',
      'cubem' => 'Cube',
      'ottd' => 'OpenTTD',
      'odamexm' => 'Odamex',
      'https' || 'http' => 'Web list',
      _ => switch (d.family) {
        'q3' => 'Quake 3',
        'q2' => 'Quake 2',
        'qw' => 'QuakeWorld',
        'd3' => 'Doom 3',
        'gs1' || 'gs3' => 'GameSpy',
        'ut2k4' || 'unreal' => 'Unreal',
        'goldsrc' => 'GoldSrc / Steam',
        _ => d.family.isEmpty ? 'Manual' : d.family,
      },
    };
  }
}
