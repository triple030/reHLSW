import 'log_redact.dart';
import 'server_net.dart' show steamKeyOf;

/// In-memory Steam Web API key session state and log redaction registration.
abstract final class SteamKeySession {
  static String _sessionKey = '';
  static bool _sessionOnly = false;
  static final Set<String> _seen = <String>{};
  static bool _registered = false;
  static const int _maxSeen = 64;

  static bool get sessionOnly => _sessionOnly;
  static String get sessionKey => _sessionKey;

  static void _ensureRedactor() {
    if (_registered) {
      return;
    }
    _registered = true;
    logRedactors.add(_redact);
  }

  static String _redact(String text) {
    var out = text;
    for (final k in _seen) {
      out = out.replaceAll(RegExp(RegExp.escape(k), caseSensitive: false), '****');
    }
    return out;
  }

  /// Registers a valid 32-hex Steam Web API key so the error log redacts it everywhere in logs.
  static void registerKey(String? raw) {
    final k = steamKeyOf(raw);
    if (k.isEmpty) {
      return;
    }
    _ensureRedactor();
    _seen.remove(k);
    _seen.add(k);
    while (_seen.length > _maxSeen) {
      _seen.remove(_seen.first);
    }
  }

  /// Sets session-only mode (key kept only in RAM for the current process, never written to disk).
  static void setSessionOnly(bool enabled, {String? key}) {
    _sessionOnly = enabled;
    if (enabled) {
      final k = steamKeyOf(key);
      _sessionKey = k;
      registerKey(k);
    } else {
      _sessionKey = '';
    }
  }

  /// Clears the in-memory session key and turns off session-only mode.
  static void clearSession() {
    _sessionKey = '';
    _sessionOnly = false;
  }

  /// Resolves the active 32-hex key: REHLSW_STEAM_KEY (fallback LB_STEAM_KEY), else RAM session key, else saved disk key.
  /// Registers any active key in [logRedactors].
  static String resolve({String? environment, String? saved}) {
    final envKey = steamKeyOf(environment);
    if (envKey.isNotEmpty) {
      registerKey(envKey);
      return envKey;
    }
    final memKey = steamKeyOf(_sessionKey);
    if (memKey.isNotEmpty) {
      registerKey(memKey);
      return memKey;
    }
    if (_sessionOnly) {
      return '';
    }
    final diskKey = steamKeyOf(saved);
    if (diskKey.isNotEmpty) {
      registerKey(diskKey);
    }
    return diskKey;
  }

  /// Test-only reset for clean state between unit tests.
  static void resetForTest() {
    _sessionKey = '';
    _sessionOnly = false;
    _seen.clear();
    if (_registered) {
      logRedactors.remove(_redact);
      _registered = false;
    }
  }
}
