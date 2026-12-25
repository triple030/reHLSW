"""Start check without a real game (07 J10b, J1h), the data side of tools/app/start_check.ps1.

Usage: python -I tools/app/start_check.py fixture DATA_DIR RECORDER_EXE
       python -I tools/app/start_check.py compare OUT_DIR NAME program|steam|guard
fixture: the data folder of bands_fixture.py gets the recorder as the program of Quake 3 Arena (with launch options
that need quoting) and a cached list of one server on 127.0.0.1 for Counter-Strike 2 (a Steam game without a program).
compare: reads NAME.starts.jsonl (what the program planned, written by its check launcher), NAME.record.jsonl (what the
recorder got) and prints one PASS/FAIL line per check. Exit code 1 when a check fails.
"""
import datetime
import json
import os
import sys

OPTIONS = '+set r_mode 4 +set name "Old Fox"'


def fixture(data, recorder):
    p = os.path.join(data, 'library.json')
    with open(p, encoding='utf-8') as f:
        lib = json.load(f)
    for e in lib:
        if e['GameKey'] == 'quake3':
            e['ExePath'] = os.path.abspath(recorder)
            e['LaunchOptions'] = OPTIONS
        if e['GameKey'] == 'counterstrike2':
            e['LaunchOptions'] = '-novid -high'
    with open(p, 'w', encoding='utf-8') as f:
        json.dump(lib, f, indent=1)
    p = os.path.join(data, 'servers.cache.json')
    with open(p, encoding='utf-8') as f:
        cache = json.load(f)
    now = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.000000Z')
    row = {'name': 'Dust Only', 'game': 'Counter-Strike 2', 'players': 3, 'max': 10, 'map': 'de_dust2', 'host': '127.0.0.1', 'port': 27015,
           'password': False, 'folder': 'csgo', 'proto': 17, 'mode': '', 'queryPort': 27015, 'bots': 0, 'version': '', 'desc': '',
           'appId': 730, 'noExtra': False, 'pingMs': 20, 'raw': {}}
    cache['Lists'].append({'Game': 'Counter-Strike 2', 'At': now, 'LeftOut': 0, 'Rows': [row]})
    with open(p, 'w', encoding='utf-8') as f:
        json.dump(cache, f)


def lines(path):
    if not os.path.exists(path):
        return []
    with open(path, encoding='utf-8') as f:
        return [json.loads(x) for x in f.read().splitlines() if x.strip()]


def split(text):
    """Arguments of a shown line: blanks part them, double quotes keep blanks."""
    out, cur, quoted, has = [], '', False, False
    for c in text:
        if c == '"':
            quoted, has = not quoted, True
        elif c == ' ' and not quoted:
            if cur or has:
                out.append(cur)
            cur, has = '', False
        else:
            cur += c
    if cur or has:
        out.append(cur)
    return out


def same_path(a, b):
    return os.path.normcase(os.path.normpath(a)) == os.path.normcase(os.path.normpath(b))


def guard(out, name):
    """16 X100: Connect in a check run without --start-log: planned and recorded, never started."""
    starts = lines(os.path.join(out, name + '.png.starts.jsonl'))
    got = lines(os.path.join(out, name + '.record.jsonl'))
    bad = 0
    for what, ok, detail in (
        ('the recorder did not run', not got, json.dumps(got)),
        ('the planned start is in the log', len(starts) == 1 and starts[0].get('kind') == 'program', json.dumps(starts)),
        ('it names the program of the library and the server', len(starts) == 1 and starts[0].get('file', '').endswith('quake3.exe')
         and any(a.startswith('127.0.0.1:') for a in starts[0].get('args', [])), ''),
        ('nothing was started', all(not s.get('started') for s in starts), ''),
    ):
        bad += 0 if ok else 1
        print('%s\t%s%s' % ('PASS' if ok else 'FAIL', what, ('\t' + detail) if detail and not ok else ''))
    return bad


def compare(out, name, kind):
    if kind == 'guard':
        return guard(out, name)
    starts = lines(os.path.join(out, name + '.starts.jsonl'))
    got = lines(os.path.join(out, name + '.record.jsonl'))
    bad = 0

    def check(what, ok, detail=''):
        nonlocal bad
        bad += 0 if ok else 1
        print('%s\t%s%s' % ('PASS' if ok else 'FAIL', what, ('\t' + detail) if detail else ''))

    runs = [s for s in starts if s['kind'] in ('program', 'link')]
    joins = [s for s in starts if s['kind'] == 'join']
    opts = [s for s in starts if s['kind'] == 'options']
    check('the program planned two starts (Launch, then the join)', len(runs) == 2, json.dumps(runs))
    check('Game Options drew one example', len(opts) == 1 and len(opts[0]['shown']) == 1, json.dumps(opts))
    if len(runs) != 2 or len(opts) != 1 or len(opts[0]['shown']) != 1:
        return 1
    launch, join = runs
    shown = opts[0]['shown'][0]
    print('launch\t' + json.dumps(launch))
    print('join\t' + json.dumps(join))
    print('options\t' + json.dumps(opts[0]))
    for g in got:
        print('record\t' + json.dumps(g))
    example = shown[len('Example: '):]
    if kind == 'steam':
        check('a Steam game starts by links only', launch['kind'] == 'link' and join['kind'] == 'link')
        check('no link was opened, no program started', not launch['started'] and not join['started'] and not got)
        check('Launch is a Steam link with the launch options', launch['url'].startswith('steam://run/') and '-novid' in launch['url'], launch['url'])
        check('the join outcome is steam', bool(joins) and joins[0]['outcome'] == 'steam', json.dumps(joins))
        want = example.replace('192.168.1.10:27015', '127.0.0.1:27015').replace('/<PASSWORD>', '')
        check('the join is the link of the example (its address, no password)', join['url'] == want, '%s | %s' % (join['url'], want))
        return bad
    check('both starts are the program', launch['kind'] == 'program' and join['kind'] == 'program')
    check('the recorder ran twice', len(got) == 2, str(len(got)))
    if len(got) != 2:
        return 1
    check('the join outcome is started', bool(joins) and joins[0]['outcome'] == 'started', json.dumps(joins))
    for what, plan, rec in (('Launch', launch, got[0]), ('join', join, got[1])):
        check('%s: the recorder is the planned program' % what, same_path(plan['file'], rec['exe']), rec['exe'])
        check('%s: the recorder got the planned arguments' % what, plan['args'] == rec['args'], '%s | %s' % (plan['args'], rec['args']))
        check('%s: the working folder is the planned one' % what, same_path(plan['workDir'], rec['cwd']), rec['cwd'])
    lo = split(opts[0]['launchOptions'])
    check('Launch got the launch options of Game Options, nothing else', got[0]['args'] == lo, '%s | %s' % (got[0]['args'], lo))
    check('the join starts with the launch options', got[1]['args'][:len(lo)] == lo)
    rest = got[1]['args'][len(lo):]
    # the example: its address is 192.168.1.10:27015; a group with a <NAME> the row has no value for is left out
    ex = split(example.replace('192.168.1.10:27015', '127.0.0.1:%d' % port_of(rest)))
    at, left = 0, []
    for tok in ex:
        if at < len(rest) and tok == rest[at]:
            at += 1
        else:
            left.append(tok)
    check('the join arguments after the launch options are the example in its order', at == len(rest), '%s | %s' % (rest, ex))
    names = [t for t in left if '<' in t]
    check('what the example shows beyond them belongs to a <NAME> the server has no value for', len(left) <= 3 * len(names), ' '.join(left))
    check('no <NAME> reached the program, no empty or doubled argument',
          not any('<' in a or a == '' for a in got[1]['args']) and all(rest.count(a) == 1 for a in rest if a.startswith(('+', '-'))))
    return bad


def port_of(args):
    for a in args:
        if a.startswith('127.0.0.1:'):
            return int(a.split(':')[1])
    return 0


if __name__ == '__main__':
    if sys.argv[1] == 'fixture':
        fixture(sys.argv[2], sys.argv[3])
    else:
        sys.exit(1 if compare(sys.argv[2], sys.argv[3], sys.argv[4]) else 0)
