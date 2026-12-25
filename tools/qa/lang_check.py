"""Language file check (13 S60 to S67): which entries the program no longer uses, which texts it asks without an entry.

Usage: python -I tools/qa/lang_check.py ROOT [ASKED_DIR] [--built]
ASKED_DIR holds the files of a test run with REHLSW_TEST_ASKED=ASKED_DIR (app/test/flutter_test_config.dart).
An entry is unused when its text is no whole literal of the program's sources, no name, not in the data files and was
not asked (design rules T9: a short word inside other code, such as Users or Status, keeps no entry alive; an entry with
placeholders, S61a: no asked text matches it and its fixed parts are not all in the sources); a text is missing when it was asked, is a
whole literal of the program's sources (not of the sample data of check runs) and has no entry in _template.txt,
unless it is a name: a game or client of the data files, or a line of tools/qa/lang_names.txt (skins, themes, protocol
names, shortcuts: shown as they are in every language). A translation must use exactly the placeholders of its English,
and exactly as many [[ ]] pairs (the words of a link in a text), each one whole and not empty.
--built also lists the asked texts that are no literal of the sources (built texts: candidates for placeholders).
Prints one report, changes nothing.
"""
import json
import os
import re
import sys

NAME = re.compile(r'\{([A-Za-z0-9_]+)\}')
MARK = re.compile(r'\[\[(.*?)\]\]', re.S)


def strings(src):
    """Every string literal of a Dart source: (line, text with interpolation as NUL, has interpolation). Adjacent literals are merged."""
    out, i, n, line = [], 0, len(src), 1

    def read(i, line):
        q = src[i]
        triple = src[i:i + 3] in ("'''", '"""')
        end = q * 3 if triple else q
        i += len(end)
        buf, built = [], False
        while i < n and not src.startswith(end, i):
            c = src[i]
            if c == '\\' and i + 1 < n:
                e = src[i + 1]
                buf.append({'n': '\n', 't': '\t', "'": "'", '"': '"', '$': '$', '\\': '\\'}.get(e, e))
                i += 2
                continue
            if c == '$':
                built = True
                if i + 1 < n and src[i + 1] == '{':
                    depth, i = 1, i + 2
                    while i < n and depth:
                        if src[i] in '\'"':
                            _, i, line, _ = read(i, line)
                            continue
                        if src[i] == '{':
                            depth += 1
                        elif src[i] == '}':
                            depth -= 1
                        elif src[i] == '\n':
                            line += 1
                        i += 1
                else:
                    i += 1
                    while i < n and (src[i].isalnum() or src[i] == '_'):
                        i += 1
                buf.append('\x00')
                continue
            if c == '\n':
                line += 1
            buf.append(c)
            i += 1
        return ''.join(buf), i + len(end), line, built

    while i < n:
        c = src[i]
        if c == '\n':
            line += 1
            i += 1
        elif src.startswith('//', i):
            j = src.find('\n', i)
            i = n if j < 0 else j
        elif src.startswith('/*', i):
            j = src.find('*/', i)
            j = n if j < 0 else j + 2
            line += src.count('\n', i, j)
            i = j
        elif c in '\'"':
            raw = i > 0 and src[i - 1] == 'r' and (i < 2 or not (src[i - 2].isalnum() or src[i - 2] == '_'))
            at = line
            if raw:
                end = src[i:i + 3] if src[i:i + 3] in ("'''", '"""') else c
                j = src.find(end, i + len(end))
                j = n if j < 0 else j
                text, built = src[i + len(end):j], False
                line += text.count('\n')
                i = j + len(end)
            else:
                text, i, line, built = read(i, line)
            out.append([at, text, built, i])
        else:
            i += 1
    merged, k = [], 0
    while k < len(out):
        at, text, built, end = out[k]
        while k + 1 < len(out):
            nat, ntext, nbuilt, nend = out[k + 1]
            between = src[end:nend]
            m = re.match(r'\s*[\'"]', between)
            if m and '\n' in between[:m.end()]:
                text, built, end = text + ntext, built or nbuilt, nend
                k += 1
            else:
                break
        merged.append((at, text, built))
        k += 1
    return merged

# sample data of check runs and measurements: never shown to a user
SAMPLES = ('dialog_shots.dart', 'perf_net.dart', 'perf_probe.dart')


def literals(root):
    """Every whole string literal of the program's sources (adjacent literals are one text)."""
    out = set()
    for d in ('app/lib', 'packages/rehlsw_core/lib', 'packages/rehlsw_platform/lib'):
        for dp, _, fn in os.walk(os.path.join(root, d)):
            for f in fn:
                if f.endswith('.dart') and not f.endswith('.g.dart') and f not in SAMPLES:
                    with open(os.path.join(dp, f), encoding='utf-8', errors='replace') as h:
                        out.update(t for _, t, built in strings(h.read()) if not built)
    return out


def names(root):
    """Texts that are names: the lines of lang_names.txt, the names and titles of the data files."""
    out = set()
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'lang_names.txt'), encoding='utf-8') as h:
        out.update(line for line in h.read().splitlines() if line.strip() and not line.startswith('#'))
    for dp, dn, fn in os.walk(os.path.join(root, 'data')):
        dn[:] = [d for d in dn if d != 'lang']
        for f in fn:
            if f.endswith(('.yml', '.yaml')):
                with open(os.path.join(dp, f), encoding='utf-8', errors='replace') as h:
                    for m in re.finditer(r'^\s*(?:- )?(?:name|title|mod-name):\s*(.+?)\s*$', h.read(), re.M):
                        out.add(m.group(1).strip('"' + "'").replace("''", "'"))
    return out


def sources(root):
    out = []
    for d in ('app/lib', 'packages/rehlsw_core/lib', 'packages/rehlsw_platform/lib'):
        for dp, _, fn in os.walk(os.path.join(root, d)):
            for f in fn:
                if f.endswith('.dart'):
                    with open(os.path.join(dp, f), encoding='utf-8', errors='replace') as h:
                        out.append(h.read())
    code = '\n'.join(out)
    # texts of the shipped data files (games, manifests, templates), never the language files themselves
    data = []
    for dp, dn, fn in os.walk(os.path.join(root, 'data')):
        dn[:] = [d for d in dn if d != 'lang']
        for f in fn:
            if f.endswith(('.yml', '.yaml', '.txt', '.json')):
                with open(os.path.join(dp, f), encoding='utf-8', errors='replace') as h:
                    data.append(h.read())
    return clean(code), clean('\n'.join(out + data)), '\n'.join(data)


def clean(blob):
    # adjacent literals 'a' 'b' are one text
    blob = re.sub(r"'\s*\n\s*'", '', blob)
    blob = re.sub(r'"\s*\n\s*"', '', blob)
    return blob.replace("\\'", "'").replace('\\$', '$').replace('\\n', '\n')


def entries(path):
    out = {}
    with open(path, encoding='utf-8') as h:
        # as the program reads them (Languages.parse): trimmed, ' => ' or '=>', \n is a break
        for raw in h.read().splitlines():
            line = raw.strip()
            if line.startswith(('#', '@')) or '=>' not in line:
                continue
            k, v = line.split(' => ', 1) if ' => ' in line else line.split('=>', 1)
            out[k.strip().replace('\\n', '\n')] = v.strip().replace('\\n', '\n')
    return out


def pattern(key):
    """The texts a placeholder entry matches, as the program builds them (Placeholders in languages.dart)."""
    out, at = '^', 0
    for m in NAME.finditer(key):
        # {n}, {n2}: a number; any other name: any text
        out += re.escape(key[at:m.start()]) + (r'(\d[\d.,]*)' if re.match(r'^n\d*$', m.group(1)) else '(.*?)')
        at = m.end()
    return re.compile(out + re.escape(key[at:]) + '$', re.S)


def marks_ok(key, text):
    """[[ ]] around the words of a link: whole pairs, none empty, none inside another, as many as the English has."""
    pairs = MARK.findall(text)
    whole = text.count('[[') == len(pairs) == text.count(']]') and all(p.strip() and '[[' not in p for p in pairs)
    return whole and len(pairs) == len(MARK.findall(key))


def esc(s):
    return s.replace('\n', '\\n')


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    root = sys.argv[1]
    asked = set()
    if len(sys.argv) > 2 and not sys.argv[2].startswith('--'):
        for f in os.listdir(sys.argv[2]):
            if f.startswith('asked-') and f.endswith('.txt'):
                with open(os.path.join(sys.argv[2], f), encoding='utf-8') as h:
                    asked.update(json.load(h))
    code, blob, data = sources(root)
    lang = os.path.join(root, 'data', 'lang')
    tpl = entries(os.path.join(lang, '_template.txt'))
    built = {k: pattern(k) for k in tpl if NAME.search(k)}
    lits, known = literals(root), names(root)

    def matched(t):
        return any(r.match(t.strip()) for r in built.values())

    def used(k):
        if k in asked:
            return True
        if k not in built:
            return k in lits or k in known or k in data
        if k in blob:
            return True
        fixed = [p.strip() for p in NAME.split(k)[::2] if p.strip()]
        return any(built[k].match(t.strip()) for t in asked) or (bool(fixed) and all(p in blob for p in fixed))

    unused = [k for k in tpl if not used(k)]
    missing = sorted(t for t in asked if len(t) >= 2 and t not in tpl and t in lits and t not in known and re.search(r'[A-Za-z]{2}', t) and not matched(t))
    print(f'template {len(tpl)} entries ({len(built)} with placeholders), unused {len(unused)}, asked {len(asked)}, missing {len(missing)}')
    for k in unused:
        print('UNUSED\t' + esc(k))
    # exit 1 on a text without an entry, an extra entry or a changed placeholder (unused entries and gaps are only listed)
    problems = len(missing)
    for t in missing:
        print('MISSING\t' + esc(t))
    if '--built' in sys.argv:
        for t in sorted(t for t in asked if t not in tpl and t not in code and re.search(r'[A-Za-z]{3}', t) and not matched(t)):
            print('BUILT\t' + esc(t))
    for f in sorted(os.listdir(lang)):
        if f.endswith('.txt') and f != '_template.txt':
            e = entries(os.path.join(lang, f))
            gap = [k for k in tpl if k not in e]
            extra = [k for k in e if k not in tpl]
            print(f'{f}: {len(e)} entries, {len(gap)} without translation, {len(extra)} not in the template')
            problems += len(extra)
            for k in extra:
                print('EXTRA\t' + f + '\t' + esc(k))
            for k in e:
                if NAME.search(k) and sorted(set(NAME.findall(k))) != sorted(set(NAME.findall(e[k]))):
                    problems += 1
                    print('PLACEHOLDERS\t' + f + '\t' + esc(k))
                if not marks_ok(k, e[k]):
                    problems += 1
                    print('MARKS\t' + f + '\t' + esc(k))
    for k in tpl:
        if not marks_ok(k, k):
            problems += 1
            print('MARKS\t_template.txt\t' + esc(k))
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
