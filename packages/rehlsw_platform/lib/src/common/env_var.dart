/// Reads `REHLSW_<name>` from [env], falling back silently to [legacy] (default `LB_<name>`).
/// Returns the first non-empty value, or null when neither is set.
String? envVar(Map<String, String> env, String name, [String? legacy]) {
  final primary = env['REHLSW_$name'];
  if (primary != null && primary.isNotEmpty) return primary;
  final fallback = env[legacy ?? 'LB_$name'];
  if (fallback != null && fallback.isNotEmpty) return fallback;
  return null;
}

/// Lookup variant of [envVar] for an injected environment reader function.
String? readEnvVar(String? Function(String) read, String name, [String? legacy]) {
  final primary = read('REHLSW_$name');
  if (primary != null && primary.isNotEmpty) return primary;
  final fallback = read(legacy ?? 'LB_$name');
  if (fallback != null && fallback.isNotEmpty) return fallback;
  return null;
}
