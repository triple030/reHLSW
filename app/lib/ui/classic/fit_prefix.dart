/// The largest `n` in 1 to [max] for which `fits(n)` holds, else 1. A prefix never measures less than a shorter one, so the
/// answer is found by doubling and halving: a few measures of short prefixes, however long the text is.
int fitPrefix(int max, bool Function(int n) fits) {
  var lo = 1;
  while (lo * 2 <= max && fits(lo * 2)) {
    lo *= 2;
  }
  var hi = lo * 2 - 1 < max ? lo * 2 - 1 : max;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    if (fits(mid)) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return lo;
}

/// [n] moved off the middle of a surrogate pair: back one, or on to the whole pair when it is the first character.
int wholeAt(String s, int n) => n < s.length && n > 0 && (s.codeUnitAt(n - 1) & 0xFC00) == 0xD800 ? (n > 1 ? n - 1 : n + 1) : n;
