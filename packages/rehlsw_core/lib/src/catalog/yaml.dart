/// The safe YAML subset of the game files (01-game-catalog yaml): blocks by indentation (spaces only), "- " lists,
/// "key: value", quoted or plain text, [a, b], comments. Everything is text. Anything else is refused at line and character.
library;

class YamlError implements Exception {
  YamlError(this.detail, this.line, this.col, [this.sourceLine = '']);
  final String detail;
  final int line, col;
  final String sourceLine;
  String file = '';
  @override
  String toString() => '$file line $line, character $col: $detail';
}

sealed class YNode {
  YNode(this.line, this.col);
  final int line, col;
}

final class YScalar extends YNode {
  YScalar(super.line, super.col, [this.value = '', this.quoted = false]);
  final String value;
  final bool quoted;
}

final class YList extends YNode {
  YList(super.line, super.col);
  final List<YNode> items = [];
}

final class YEntry {
  YEntry(this.key, this.keyLine, this.keyCol, this.value);
  final String key;
  final int keyLine, keyCol;
  final YNode value;
}

final class YMap extends YNode {
  YMap(super.line, super.col);
  final List<YEntry> items = [];
  YNode? get(String key) {
    for (final i in items) {
      if (i.key == key) return i.value;
    }
    return null;
  }
}

abstract final class Yaml {
  static const int maxBytes = 4 * 1024 * 1024, maxDepth = 24, maxNodes = 100000;

  static YNode parse(String text, [String fileName = '']) {
    try {
      return _Parser(text).run();
    } on YamlError catch (e) {
      e.file = fileName;
      rethrow;
    }
  }
}

class _Ln {
  _Ln(this.no, this.indent, this.colBase, this.text, this.source);
  final int no, indent, colBase;
  final String text, source;
}

bool _isItem(String t) => t == '-' || t.startsWith('- ');

String _trimStart(String s) {
  var i = 0;
  while (i < s.length && _isWs(s.codeUnitAt(i))) {
    i++;
  }
  return s.substring(i);
}

String _trimEnd(String s) {
  var i = s.length;
  while (i > 0 && _isWs(s.codeUnitAt(i - 1))) {
    i--;
  }
  return s.substring(0, i);
}

String _trim(String s) => _trimStart(_trimEnd(s));

// Unicode whitespace characters for YAML scalar trimming.
bool _isWs(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    c == 0x85 ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000;

class _Parser {
  _Parser(String text) {
    if (text.length > Yaml.maxBytes) {
      throw YamlError('The file is larger than ${Yaml.maxBytes ~/ 1024 ~/ 1024} MB.', 1, 1);
    }
    if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) text = text.substring(1);
    var no = 0;
    for (final raw0 in text.split('\n')) {
      no++;
      var raw = raw0;
      while (raw.endsWith('\r')) {
        raw = raw.substring(0, raw.length - 1);
      }
      var ind = 0;
      while (ind < raw.length && raw[ind] == ' ') {
        ind++;
      }
      if (ind < raw.length && raw[ind] == '\t') {
        throw YamlError('A TAB is not allowed for indentation, use spaces.', no, ind + 1, raw);
      }
      final content = _trimEnd(_stripComment(raw, ind, no));
      if (content.length <= ind) continue;
      final t = content.substring(ind);
      if (ind == 0 && (t == '---' || t.startsWith('--- ') || t == '...')) {
        throw YamlError('Several documents in one file (---) are not supported.', no, 1, raw);
      }
      _l.add(_Ln(no, ind, ind + 1, t, raw));
    }
  }

  final List<_Ln> _l = [];
  int _p = 0, _nodes = 0;

  static String _stripComment(String s, int from, int no) {
    var tokenStart = true;
    for (var i = from; i < s.length; i++) {
      final c = s[i];
      if (tokenStart && (c == '"' || c == "'")) {
        var j = i + 1;
        for (; j < s.length; j++) {
          if (c == '"' && s[j] == r'\') {
            j++;
            continue;
          }
          if (s[j] == c) {
            if (c == "'" && j + 1 < s.length && s[j + 1] == "'") {
              j++;
              continue;
            }
            break;
          }
        }
        if (j >= s.length) throw YamlError('This quote is never closed.', no, i + 1, s);
        i = j;
        tokenStart = false;
        continue;
      }
      if (c == '#' && (i == from || s[i - 1] == ' ' || s[i - 1] == '\t')) return s.substring(0, i);
      if (c == ' ') continue;
      tokenStart = (c == ':' && (i + 1 >= s.length || s[i + 1] == ' ')) ||
          c == '[' ||
          c == ',' ||
          (c == '-' && (i + 1 >= s.length || s[i + 1] == ' '));
    }
    return s;
  }

  YNode run() {
    if (_l.isEmpty) return YMap(1, 1);
    if (_l[0].indent != 0) throw _err('The first line must not be indented.', _l[0], 1);
    final r = _block(0, 0);
    if (_p < _l.length) {
      throw _err('This line is indented differently from the lines before it.', _l[_p], 1);
    }
    return r;
  }

  YamlError _err(String msg, _Ln l, int colInText) =>
      YamlError(msg, l.no, l.colBase + colInText - 1, l.source);

  T _count<T extends YNode>(T n) {
    if (++_nodes > Yaml.maxNodes) {
      throw YamlError('More than ${Yaml.maxNodes} entries in one file.',
          _l[_p < _l.length - 1 ? _p : _l.length - 1].no, 1);
    }
    return n;
  }

  YNode _block(int indent, int depth) {
    if (depth > Yaml.maxDepth) throw _err('Nested deeper than ${Yaml.maxDepth} levels.', _l[_p], 1);
    return _isItem(_l[_p].text) ? _list(indent, depth) : _map(indent, depth);
  }

  YNode _list(int indent, int depth) {
    final list = _count(YList(_l[_p].no, _l[_p].colBase));
    while (_p < _l.length && _l[_p].indent == indent) {
      final l = _l[_p];
      if (!_isItem(l.text)) {
        throw _err('A list item ("- ...") was expected here, not a "key: value".', l, 1);
      }
      var rest = l.text.length > 1 ? l.text.substring(2) : '';
      final skip = rest.length - _trimStart(rest).length;
      rest = _trimStart(rest);
      final at = l.text.length > 1 ? 2 + skip : 1;
      if (rest.isEmpty) {
        _p++;
        list.items.add(_p < _l.length && _l[_p].indent > indent
            ? _block(_l[_p].indent, depth + 1)
            : _count(YScalar(l.no, l.colBase)));
        continue;
      }
      if (_isItem(rest) || _looksLikeEntry(rest)) {
        _l[_p] = _Ln(l.no, l.indent + at, l.colBase + at, rest, l.source);
        list.items.add(_block(l.indent + at, depth + 1));
        continue;
      }
      _p++;
      list.items.add(_value(rest, l, at));
      if (_p < _l.length && _l[_p].indent > indent) {
        throw _err('This line is indented below a list item that already has its text.', _l[_p], 1);
      }
    }
    if (_p < _l.length && _l[_p].indent > indent) {
      throw _err('This line is indented more than the list items before it.', _l[_p], 1);
    }
    return list;
  }

  YNode _map(int indent, int depth) {
    final map = _count(YMap(_l[_p].no, _l[_p].colBase));
    final firstLine = <String, int>{};
    while (_p < _l.length && _l[_p].indent == indent) {
      final l = _l[_p];
      if (_isItem(l.text)) {
        throw _err('A "key: value" was expected here, not a list item ("- ...").', l, 1);
      }
      final (key, vstart) = _key(l);
      final first = firstLine[key];
      if (first != null) {
        throw _err('The key "$key" is used twice in this block (first in line $first).', l, 1);
      }
      firstLine[key] = l.no;
      var rest = l.text.substring(vstart);
      final skip = rest.length - _trimStart(rest).length;
      rest = _trimStart(rest);
      _p++;
      YNode val;
      if (rest.isEmpty) {
        val = _p < _l.length && _l[_p].indent > indent
            ? _block(_l[_p].indent, depth + 1)
            : _count(YScalar(l.no, l.colBase));
      } else {
        val = _value(rest, l, vstart + skip);
        if (_p < _l.length && _l[_p].indent > indent) {
          throw _err('This line is indented below "$key", but "$key" already has its value on its own line.',
              _l[_p], 1);
        }
      }
      map.items.add(YEntry(key, l.no, l.colBase, val));
    }
    if (_p < _l.length && _l[_p].indent > indent) {
      throw _err(
          'This line is indented more than the lines before it, but there is no key above it to nest under.',
          _l[_p],
          1);
    }
    return map;
  }

  static bool _looksLikeEntry(String t) {
    if (t.startsWith('[') || t.startsWith('{')) return false;
    var i = 0;
    if (t[0] == '"' || t[0] == "'") {
      final j = _closeQuote(t, 0);
      if (j < 0) return false;
      i = j + 1;
      while (i < t.length && t[i] == ' ') {
        i++;
      }
      return i < t.length && t[i] == ':' && (i + 1 >= t.length || t[i + 1] == ' ');
    }
    for (; i < t.length; i++) {
      if (t[i] == ':' && (i + 1 >= t.length || t[i + 1] == ' ')) return true;
    }
    return false;
  }

  static int _closeQuote(String t, int open) {
    final q = t[open];
    for (var j = open + 1; j < t.length; j++) {
      if (q == '"' && t[j] == r'\') {
        j++;
        continue;
      }
      if (t[j] == q) {
        if (q == "'" && j + 1 < t.length && t[j + 1] == "'") {
          j++;
          continue;
        }
        return j;
      }
    }
    return -1;
  }

  (String, int) _key(_Ln l) {
    final t = l.text;
    final c = t[0];
    if ('&*!|>%@`?{['.contains(c)) throw _err(_unsupported(c), l, 1);
    if (c == '"' || c == "'") {
      final j = _closeQuote(t, 0);
      if (j < 0) throw _err('This quote is never closed.', l, 1);
      var k = j + 1;
      while (k < t.length && t[k] == ' ') {
        k++;
      }
      if (k >= t.length || t[k] != ':' || (k + 1 < t.length && t[k + 1] != ' ')) {
        throw _err('A ":" was expected after the quoted key.', l, k + 1);
      }
      return (_unquote(t.substring(0, j + 1), l, 0), k + 1);
    }
    for (var i = 0; i < t.length; i++) {
      if (t[i] == ':' && (i + 1 >= t.length || t[i + 1] == ' ')) {
        final key = _trimEnd(t.substring(0, i));
        if (key.isEmpty) throw _err('The key before ":" is empty.', l, i + 1);
        return (key, i + 1);
      }
    }
    throw _err('Expected "key: value" here, but there is no ": " (a colon and a space) in this line.', l,
        t.length + 1);
  }

  static String _unsupported(String c) => switch (c) {
        '&' => 'Anchors (&) are not supported.',
        '*' => 'Aliases (*) are not supported.',
        '!' => 'Tags (!) are not supported.',
        '|' || '>' =>
          'Multi line texts (| and >) are not supported, write the text on one line (in quotes if needed).',
        '%' => 'Directives (%) are not supported.',
        '?' => 'Complex keys (?) are not supported.',
        '{' => 'Inline maps ({ }) are not supported, write each entry on its own line.',
        '[' => 'A list cannot be a key.',
        _ => 'A text cannot start with "$c" in YAML. Put the whole text in quotes.',
      };

  YNode _value(String v, _Ln l, int at) {
    final c = v[0];
    final col = at + 1;
    if ('&*!|>%@`{'.contains(c) || (c == '?' && (v.length == 1 || v[1] == ' '))) {
      throw _err(_unsupported(c), l, col);
    }
    if (c == '"' || c == "'") {
      final j = _closeQuote(v, 0);
      if (j < 0) throw _err('This quote is never closed.', l, col);
      if (_trim(v.substring(j + 1)).isNotEmpty) {
        var after = j + 1;
        while (after < v.length && v[after] == ' ') {
          after++;
        }
        throw _err('There is text after the closing quote.', l, col + after);
      }
      return _count(YScalar(l.no, l.colBase + col - 1, _unquote(v.substring(0, j + 1), l, col - 1), true));
    }
    if (c == '[') {
      final list = _count(YList(l.no, l.colBase + col - 1));
      var i = 1;
      while (true) {
        while (i < v.length && v[i] == ' ') {
          i++;
        }
        if (i >= v.length) {
          throw _err(
              'This list is never closed with "]" (a list in one line must end on the same line).', l, col);
        }
        if (v[i] == ']') {
          i++;
          break;
        }
        if (v[i] == '[' || v[i] == '{') {
          throw _err('A list inside a list in one line is not supported, write it as lines with "- ".', l,
              col + i);
        }
        YScalar item;
        if (v[i] == '"' || v[i] == "'") {
          final j = _closeQuote(v, i);
          if (j < 0) throw _err('This quote is never closed.', l, col + i);
          item = _count(YScalar(
              l.no, l.colBase + col + i - 1, _unquote(v.substring(i, j + 1), l, col + i - 1), true));
          i = j + 1;
        } else {
          var j = i;
          while (j < v.length && v[j] != ',' && v[j] != ']') {
            j++;
          }
          if (j >= v.length) {
            throw _err(
                'This list is never closed with "]" (a list in one line must end on the same line).', l, col);
          }
          final raw = v.substring(i, j);
          final colon = raw.indexOf(': ');
          if (colon >= 0) {
            throw _err('A text inside [ ] cannot contain ": " , put it in quotes.', l, col + i + colon);
          }
          item = _count(YScalar(l.no, l.colBase + col + i - 1, _trim(raw)));
          i = j;
        }
        list.items.add(item);
        while (i < v.length && v[i] == ' ') {
          i++;
        }
        if (i < v.length && v[i] == ',') {
          i++;
        } else if (i < v.length && v[i] == ']') {
          i++;
          break;
        } else {
          throw _err('A "," or "]" was expected here.', l, col + (i < v.length - 1 ? i : v.length - 1));
        }
      }
      if (_trim(v.substring(i)).isNotEmpty) {
        var after = i;
        while (after < v.length && v[after] == ' ') {
          after++;
        }
        throw _err('There is text after the closing "]".', l, col + after);
      }
      return list;
    }
    final bad = v.indexOf(': ');
    if (bad >= 0 || v.endsWith(':')) {
      throw _err('A text cannot contain ": " (colon and space) unless it is in quotes.', l,
          col + (bad >= 0 ? bad : v.length - 1));
    }
    return _count(YScalar(l.no, l.colBase + col - 1, v));
  }

  String _unquote(String q, _Ln l, int at) {
    final k = q[0];
    final s = q.substring(1, q.length - 1);
    if (k == "'") return s.replaceAll("''", "'");
    final sb = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (s[i] != r'\') {
        sb.write(s[i]);
        continue;
      }
      i++;
      if (i >= s.length) throw _err('A backslash at the end of the text.', l, at + 1 + i);
      switch (s[i]) {
        case r'\':
          sb.write(r'\');
        case '"':
          sb.write('"');
        case 'n':
          sb.write('\n');
        case 't':
          sb.write('\t');
        case '/':
          sb.write('/');
        default:
          throw _err(
              'The escape \\${s[i]} is not known; use \\\\ for a backslash, \\" for a quote, \\n, \\t.', l,
              at + 1 + i);
      }
    }
    return sb.toString();
  }
}
