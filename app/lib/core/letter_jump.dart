/// The entry a typed letter or digit goes to in an open menu or a list (design rules: menus and lists): the next one after [from] whose label starts with [ch], case blind, going
/// round; null when none. One rule for menus, the Games list, the server list and the Settings lists.
int? letterJump(int n, int from, String ch, String Function(int i) label, {bool Function(int i)? choosable}) {
  final want = ch.toLowerCase();
  if (want.trim().isEmpty) {
    return null;
  }
  for (var s = 1; s <= n; s++) {
    final i = ((from < 0 ? -1 : from) + s) % n;
    if ((choosable?.call(i) ?? true) && label(i).toLowerCase().startsWith(want)) {
      return i;
    }
  }
  return null;
}
