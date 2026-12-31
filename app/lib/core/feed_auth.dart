import 'package:rehlsw_core/rehlsw_core.dart' show FeedAuth;

import 'log_redact.dart';
import 'version.dart' show appVersion;

const String _kFeedKid = String.fromEnvironment('REHLSW_FEED_KID');
const String _kFeedHmac = String.fromEnvironment('REHLSW_FEED_HMAC');

final Set<String> _registeredSecrets = <String>{};
bool _redactorAdded = false;

String _redactFeedSecrets(String text) {
  var out = text;
  for (final secret in _registeredSecrets) {
    out = out.replaceAll(secret, '****');
  }
  return out;
}

void _registerFeedSecret(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return;
  }
  if (!_redactorAdded) {
    _redactorAdded = true;
    logRedactors.add(_redactFeedSecrets);
  }
  _registeredSecrets.add(trimmed);
}

/// Builds a [FeedAuth] from base64 compile-time credentials and registers the raw secret for log redaction.
FeedAuth buildAppFeedAuth({
  String kid = _kFeedKid,
  String hmacBase64 = _kFeedHmac,
  String version = appVersion,
}) {
  _registerFeedSecret(hmacBase64);
  return FeedAuth.fromBase64(
    kid: kid,
    base64Key: hmacBase64,
    appVersion: version,
  );
}

/// Shared official hosted feed auth compiled into signed desktop releases (unconfigured on self-builds).
final FeedAuth appFeedAuth = buildAppFeedAuth();

/// True when desktop feed [url] is active with [auth].
/// Unsigned self-builds disable the official hosted feed URL while keeping custom feed URLs working.
bool hasEffectiveDesktopFeedUrl(String url, {FeedAuth? auth}) {
  final effective = url.trim();
  if (effective.isEmpty) {
    return false;
  }
  final resolved = auth ?? appFeedAuth;
  return resolved.isConfigured || !resolved.isOfficialFeedUrl(effective);
}
