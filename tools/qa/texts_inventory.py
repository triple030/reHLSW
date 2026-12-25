"""Inventory of every text a user can see: text, where, looks, kind.

Usage: python -I tools/qa/texts_inventory.py ROOT ASKED_DIR [MENUS_DIR] > texts.tsv
ASKED_DIR holds the files of a test run with REHLSW_TEST_ASKED=ASKED_DIR (every text `tr` was asked for).
MENUS_DIR (optional) holds the `*.menus.txt` files of `tools/app/menu_check.ps1` (dist/menus): a menu entry then
names the menus and the looks it was seen in. The column entry says whether the text has an entry in the language
files (yes, placeholder), is a name (tools/qa/lang_names.txt), data (client files) or has none (no).
A text is in the inventory when it is a literal of the sources and was asked, has an entry in data/lang/_template.txt,
or stands in a control that shows text (menu entry, button, tool tip, title); texts the program builds are listed by
their placeholder entry or as kind `built`; then the sentences of the sources no test asked for (error paths), and
the texts of the client files (data/gamedownloader).
Where, looks and kind are read from the source file and the line the literal stands in: a help to find the text,
not a proof. Prints one table, changes nothing.
"""
import json
import os
import re
import sys

NAME = re.compile(r'\{([A-Za-z0-9_]+)\}')

WHERE = [
    (r'ui/servers/toolbar', 'Servers: tool bar'),
    (r'ui/servers/sidebar', 'Servers: sidebar'),
    (r'ui/servers/bottom_parts', 'Servers: footer and nav bar'),
    (r'ui/servers/details_band', 'Servers: Preview band'),
    (r'ui/servers/rcon_band', 'Servers: Rcon band'),
    (r'ui/servers/lists_parts', 'Servers: Lists tab, list dialogs'),
    (r'ui/servers/server_list', 'Servers: server list'),
    (r'ui/servers/classic_servers', 'Servers window (2003 Original)'),
    (r'ui/servers/retro_', 'Servers window (reHLSW Retro)'),
    (r'ui/servers/info_window', 'Server info window'),
    (r'ui/servers/join_dialogs', 'Join dialogs'),
    (r'ui/servers/sources_window', 'Server sources window'),
    (r'ui/servers/', 'Servers window'),
    (r'ui/games/add_game|core/add_game', 'Add a game'),
    (r'ui/games/game_options|library_options', 'Game Options'),
    (r'ui/games/games_dialogs|ui/games/dialog_|core/install', 'Games dialogs (install, rename, uninstall)'),
    (r'ui/games/game_file_problems', 'Game files notice'),
    (r'ui/games/whats_new', "What's New"),
    (r'ui/games/|core/games|core/game_actions|library/game_actions', 'Games window'),
    (r'ui/settings/|core/settings_controller', 'Settings'),
    (r'ui/home/about|core/credits|core/news', 'Credits and News'),
    (r'ui/home/crash|core/crash', 'Crash notice'),
    (r'core/tray_menu', 'Tray menu'),
    (r'ui/window/', 'Window frame'),
    (r'ui/widgets/', 'Shared controls'),
    (r'ui/classic/', 'Shared parts (2003 Original)'),
    (r'core/rcon|/rcon/', 'Servers: Rcon band'),
    (r'core/join|/join/', 'Join flow'),
    (r'core/servers_model|core/rows|/servers/', 'Servers window (model)'),
    (r'/updates/|core/services', 'Updates'),
    (r'/library/', 'Library (core)'),
    (r'/masters/|/query/|/filter/', 'Scans (core)'),
    (r'main\.dart', 'Program start'),
]

LOOKS = [
    (r'_2003|px2003|classic_servers|old_parts|dialog_old|rcon_band_old|ui/classic/', '2003'),
    (r'retro_', 'Retro'),
    (r'ui/servers/sidebar|ui/servers/toolbar', 'reHLSW'),
]

KIND = [
    (r'MenuEntry\(|menu\(|Menu\b.*\[|gameMenu|GameAct', 'menu entry'),
    (r'\btip:|tooltip|Tip\(|RetroTool\(', 'tool tip'),
    (r'Button|button\(|buttons:|label:', 'button'),
    (r'title:|Title\(|windowTitle|heading', 'title'),
    (r'hint:|placeholder|hintText', 'hint'),
    (r'CheckBox|PxCheck|check\(|Toggle', 'check box'),
    (r'note\(|notice|footerNote|setNote|error|Error|problem', 'notice'),
]


def strings(src):
    """Every string literal of a Dart source: (line, text with ${...} as {}, has interpolation). Adjacent literals
    are one text."""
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
    # merge adjacent literals: only blanks between the end of one and the start of the next
    merged, k = [], 0
    while k < len(out):
        at, text, built, end = out[k]
        while k + 1 < len(out):
            nat, ntext, nbuilt, nend = out[k + 1]
            # only blanks and a line break between the end of one and the opening quote of the next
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


def entries(path):
    out = []
    with open(path, encoding='utf-8') as h:
        for raw in h.read().splitlines():
            line = raw.strip()
            if line.startswith(('#', '@')) or '=>' not in line:
                continue
            k = line.split(' => ', 1)[0] if ' => ' in line else line.split('=>', 1)[0]
            out.append(k.strip().replace('\\n', '\n'))
    return out


def pattern(key):
    out, at = '^', 0
    for m in NAME.finditer(key):
        out += re.escape(key[at:m.start()]) + (r'(\d[\d.,]*)' if re.match(r'^n\d*$', m.group(1)) else '(.*?)')
        at = m.end()
    return re.compile(out + re.escape(key[at:]) + '$', re.S)


def first(table, s, default):
    for rx, name in table:
        if re.search(rx, s):
            return name
    return default


def shape(t):
    """The kind a text has by its form, when the line it stands in says nothing."""
    s = t.strip()
    if s.endswith('...') and len(s) < 40:
        return 'label (opens a window)'
    if s.endswith(':'):
        return 'field label'
    if s.endswith(('.', '?', '!')):
        return 'sentence'
    if s.upper() == s and re.search(r'[A-Z]{3}', s):
        return 'heading'
    return 'label'


def esc(s):
    return s.replace('\t', ' ').replace('\n', '\\n')


def lang_names(root):
    """The lines of tools/qa/lang_names.txt: names shown as they are in every language."""
    with open(os.path.join(root, 'tools', 'qa', 'lang_names.txt'), encoding='utf-8') as h:
        return {line for line in h.read().splitlines() if line.strip() and not line.startswith('#')}


def main():
    sys.stdout.reconfigure(encoding='utf-8', newline='\n')
    root, asked_dir = sys.argv[1], sys.argv[2]
    menus_dir = sys.argv[3] if len(sys.argv) > 3 else ''
    asked = set()
    for f in os.listdir(asked_dir):
        if f.startswith('asked-') and f.endswith('.txt'):
            with open(os.path.join(asked_dir, f), encoding='utf-8') as h:
                asked.update(json.load(h))
    tpl = entries(os.path.join(root, 'data', 'lang', '_template.txt'))
    tplset = set(tpl)
    built = {k: pattern(k) for k in tpl if NAME.search(k)}

    seen_in, seen_menu = {}, {}  # menu entry -> looks it was seen in, menus it stands in (menu_check.ps1)
    if menus_dir and os.path.isdir(menus_dir):
        for dp, dn, fn in os.walk(menus_dir):
            dn[:] = [d for d in dn if d != 'data']  # the data folders of the runs
            for f in fn:
                if f.endswith('.menus.txt'):
                    look = os.path.basename(dp)
                    menu = re.sub(r'-(dark|bright)\.png\.menus\.txt$', '', f)
                    with open(os.path.join(dp, f), encoding='utf-8', errors='replace') as h:
                        for line in h.read().splitlines():
                            p = line.split('\t')
                            if len(p) < 6 or p[0] != 'menu':
                                continue
                            for e in p[5].split(' | '):
                                e = re.sub(r'^~?(\[[x ]\] )?', '', e.strip())
                                e = re.sub(r' >$', '', e)
                                if e and e != '-':
                                    seen_in.setdefault(e, set()).add(look)
                                    seen_menu.setdefault(e, set()).add(menu)

    covered = set()  # built texts with a placeholder entry
    unreached = {}  # sentences of the sources no test asked for: text -> (file, line, where)
    found = {}  # text -> list of (file, line, kind, looks, where)
    for d in ('app/lib', 'packages/rehlsw_core/lib', 'packages/rehlsw_platform/lib'):
        for dp, _, fn in os.walk(os.path.join(root, d)):
            for f in sorted(fn):
                # generated files and the sample data of check runs hold no text of a window
                if not f.endswith('.dart') or f.endswith('.g.dart') or f in ('dialog_shots.dart', 'perf_net.dart', 'perf_probe.dart'):
                    continue
                path = os.path.join(dp, f)
                rel = os.path.relpath(path, root).replace('\\', '/')
                with open(path, encoding='utf-8', errors='replace') as h:
                    src = h.read()
                lines = src.split('\n')
                for at, text, is_built in strings(src):
                    if len(text.strip()) < 2 or not re.search(r'[A-Za-z]{2}', text) or re.search(r'://|\.txt$|\.yml$|^usergames/', text):
                        continue
                    key = text.replace('\x00', '{}')
                    code = lines[at - 1] if at - 1 < len(lines) else ''
                    control = first(KIND, code, '')
                    known = text in asked or text in tplset
                    if is_built:
                        rx = re.compile('^' + '(.*?)'.join(re.escape(p) for p in text.split('\x00')) + '$', re.S)
                        fixed = text.replace('\x00', '')
                        hits = [a for a in asked if rx.match(a)] if len(fixed.strip()) >= 3 else []
                        known = len(fixed.strip()) >= 3 and (bool(hits) or any(rx.match(NAME.sub('x', k)) for k in built))
                        # a built text has its entry when a text it was asked as matches a placeholder entry
                        if any(a in tplset or any(r.match(a.strip()) for r in built.values()) for a in hits):
                            covered.add(key)
                    if not known and not (control in ('menu entry', 'tool tip') and re.match(r'[A-Z(]', text) and not re.search(r'[_/\\]|^[A-Z]+$', text)):
                        # a sentence no test asked for (an error path): listed apart, it has no entry
                        fixed = text.replace('\x00', '').strip()
                        if re.match(r'[A-Z"]', fixed) and ' ' in fixed and fixed.endswith(('.', '?', '!')) and not re.search(r'\blog[.(]|assert|^\s*///?|RegExp', code):
                            unreached.setdefault(key, []).append((rel, at, first(WHERE, rel, rel)))
                        continue
                    found.setdefault(key, []).append((rel, at, control or shape(text), first(LOOKS, rel, 'all'), first(WHERE, rel, rel)))

    names = lang_names(root)
    shapes = {NAME.sub('{}', k) for k in built}

    def entry_of(text):
        if text in tplset:
            return 'yes'
        if text in shapes or text in covered or any(r.match(text) for r in built.values()):
            return 'placeholder'
        return 'name' if text in names else 'no'

    def looks_seen(text):
        s = seen_in[text]
        return 'all looks' if len(s) >= 4 else 'seen in ' + ', '.join(sorted(s))

    rows = []
    for text, places in found.items():
        where = '; '.join(sorted({p[4] for p in places}))
        looks = sorted({p[3] for p in places})
        looks = 'all' if 'all' in looks else ', '.join(looks)
        kinds = '; '.join(sorted({p[2] for p in places}))
        if text in seen_in:
            looks = looks_seen(text)
            where += '; menus ' + ', '.join(sorted(seen_menu[text]))
            kinds = '; '.join(sorted(set(kinds.split('; ')) | {'menu entry'}))
        src = ' '.join(sorted({'%s:%d' % (p[0].split('/')[-1], p[1]) for p in places})[:6])
        rows.append((text, where, looks, kinds, entry_of(text), src))
    for text in seen_in:
        if text not in found:
            rows.append((text, 'menus ' + ', '.join(sorted(seen_menu[text])), looks_seen(text), 'menu entry (built or data)', entry_of(text), 'tools/app/menu_check.ps1'))
    # entries of the template no literal stands for (texts built from parts) and asked texts that are no literal
    for k in tpl:
        if k not in found and not any(NAME.sub('{}', k) == f for f in found):
            rows.append((k, 'built by the program', 'all', 'built (placeholder entry)' if k in built else shape(k), 'yes', 'data/lang/_template.txt'))
    rows.sort(key=lambda r: (r[1], r[0].lower()))
    print('text\twhere\tlooks\tkind\tentry\tsource')
    for r in rows:
        print('\t'.join(esc(x) for x in r))

    for text, places in sorted(unreached.items(), key=lambda kv: (kv[1][0][2], kv[0].lower())):
        if text in found:
            continue
        src = ' '.join(sorted({'%s:%d' % (p[0].split('/')[-1], p[1]) for p in places})[:4])
        print('	'.join((esc(text), '; '.join(sorted({p[2] for p in places})), 'all', 'sentence (no test asks for it)', entry_of(text), src)))

    # client files: the texts the install windows show
    gd = os.path.join(root, 'data', 'gamedownloader')
    for f in sorted(os.listdir(gd)):
        if not f.endswith('.yml'):
            continue
        with open(os.path.join(gd, f), encoding='utf-8') as h:
            for n, line in enumerate(h.read().splitlines(), 1):
                m = re.match(r'\s*(?:- )?(name|about|info|group|eula-name|title):\s*(.+)$', line)
                note = re.match(r'\s+- ([A-Z].*)$', line)
                if m:
                    print('\t'.join((esc(m.group(2).strip('"\'')), 'Install window (client file)', 'all', 'client ' + m.group(1), 'data', '%s:%d' % (f, n))))
                elif note and not line.strip().startswith('- name'):
                    print('\t'.join((esc(note.group(1)), 'Install window (client file)', 'all', 'client note', 'data', '%s:%d' % (f, n))))


if __name__ == '__main__':
    main()
