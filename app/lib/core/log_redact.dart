/// Every log that hides secrets (join and rcon passwords, 16 X40) registers here so errors.log redacts with all of them.
final Set<String Function(String)> logRedactors = <String Function(String)>{};

final RegExp _queryKey = RegExp(r'([?&]key=)[^&\s"<>]+', caseSensitive: false);

String redactAll(String text) {
  var t = text.replaceAllMapped(_queryKey, (m) => '${m.group(1)}****');
  for (final r in logRedactors) {
    t = r(t);
  }
  return t;
}
