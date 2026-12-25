"""Data folder for live checks of the Servers bands and the Games window (fake servers on 127.0.0.1 only).

Usage: python -I tools/app/bands_fixture.py OUT_DIR [dark|bright] [KEY=VALUE ...]
Writes settings.json (theme, bands, extra Ini keys), servers.cache.json (the 20 rows of the design on 127.0.0.1, row 5 on
27960 answers through tools/app/fake_rcon.py, the rest stay silent), library.json (six games of the design), history.json
(the three Recent servers of the design; history=none leaves it out).
"""
import datetime
import json
import os
import sys

ROWS = [
    ('Frag Fest #1', 'FFA', 0, 16, 'q3dm17', 18, '1.32c', False), ('Quake Classics', 'CTF', 9, 16, 'q3ctf4', 21, '1.32c', True),
    ('Old School Tourney', 'Tourney', 7, 16, 'q3tourney4', 31, '1.32c', False), ('Midnight Duel', 'FFA', 16, 16, 'q3dm13', 34, '1.32c', False),
    ('^1Red^7 Rail Arena', 'CTF', 12, 16, 'q3dm6', 44, '1.32c', False), ('Team Arena Retro', 'Tourney', 6, 16, 'pro-q3tourney7', 47, '1.32c', False),
    ('CPMA Duel EU', 'FFA', 4, 16, 'q3ctf4', 57, '1.32c', False), ('q3 LAN Relay', 'CTF', 13, 16, 'q3dm1', 60, '1.32c', False),
    ('Instagib Madness', 'Tourney', 11, 16, 'q3dm13', 70, '1.32c', False), ('Weekend Warriors', 'FFA', 3, 16, 'ztn3tourney1', 73, '1.32c', False),
    ('Clan Base CTF', 'CTF', 1, 16, 'pro-q3tourney7', 83, '1.32c', True), ('Excessive Plus', 'Tourney', 10, 16, 'q3dm17', 86, '1.32c', False),
    ('Newbie Friendly FFA', 'FFA', 8, 16, 'q3dm1', 96, '1.32c', False), ('Vanilla Quake Only', 'CTF', 0, 16, 'q3tourney4', 99, '1.32c', True),
    ('Rocket Arena 3', 'Tourney', 15, 16, 'ztn3tourney1', 109, '1.32c', False), ('North Duel League', 'FFA', 7, 16, 'q3dm6', 112, '1.32c', False),
    ('OSP TDM Night', 'CTF', 5, 16, 'q3dm17', 122, '1.32c', False), ('Railgun Heaven', 'Tourney', 14, 16, 'q3ctf4', 125, '1.32c', False),
    ('Defrag Run Server', 'FFA', 12, 16, 'q3tourney4', 135, '1.32b', False), ('Freeze Tag Fun', 'Tourney', 2, 16, 'q3dm6', 148, '1.32c', False),
]

GAMES = [('Counter-Strike 2', 'counterstrike2', 730, '', ''), ('Half-Life (WON)', 'halflife_won', 0, '', '1.1.0.9'),
         ('Quake 3 Arena', 'quake3', 0, '', '1.32c'), ('QuakeWorld', 'quakeworld', 0, 'ezQuake', '3.6'),
         ('Unreal Tournament', 'ut99', 0, '', '436'), ('Wolfenstein: Enemy Territory', 'wolfenstein_et', 0, 'ET: Legacy', '2.83')]


def main():
    out = sys.argv[1]
    theme = sys.argv[2] if len(sys.argv) > 2 else 'dark'
    os.makedirs(out, exist_ok=True)
    ini = {'ui.skin': 'reHLSW', 'ui.theme': 'reHLSW Bright' if theme == 'bright' else 'reHLSW Dark', 'ui.density': 'design',
           'srv.tab': '0', 'srv.game.0': 'Quake 3 Arena', 'srv.sel.0': '127.0.0.1:27960', 'srv.sidebar': '1', 'srv.filters': '1',
           'srv.info': '0', 'srv.rcon': '0', 'srv.hideFake': '1', 'lib.found': '1', 'lists.service': '0', 'links.register': '0',
           'games.pinned': 'quake3,counterstrike2,ut99',
           'games.recent': 'wolfenstein_et,Counter-Strike 1.6,battlefield1942,callofduty4,openttd'}
    nocache = False
    owner = False
    history = True
    for kv in sys.argv[3:]:
        k, _, v = kv.partition('=')
        if k == 'nocache':
            nocache = True
            continue
        if k == 'history':
            history = v != 'none'
            continue
        if k == 'library' and v == 'owner':
            # a library of the kind in tests/golden/08-library/games-list-rows
            owner = True
            continue
        ini[k] = v.replace('_', ' ') if k.startswith('srv.game.') else v
    with open(os.path.join(out, 'settings.json'), 'w', encoding='utf-8') as f:
        json.dump({'Ini': ini}, f, indent=1)
    now = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.000000Z')
    rows = []
    for i, (name, mode, pl, mx, mp, ping, ver, lock) in enumerate(ROWS):
        port = 27960 if i == 4 else 27961 + i
        bots = 2 if i in (4, 8) else 0
        rows.append({'name': name, 'game': 'Quake 3 Arena', 'players': pl + bots, 'max': mx, 'map': mp, 'host': '127.0.0.1', 'port': port,
                     'password': lock, 'folder': '', 'proto': 68, 'mode': mode, 'queryPort': port, 'bots': bots, 'version': ver,
                     'desc': '', 'appId': 0, 'noExtra': False, 'pingMs': ping, 'raw': {}})
    with open(os.path.join(out, 'servers.cache.json'), 'w', encoding='utf-8') as f:
        # nocache: no list kept, the game is scanned at the start (check runs with DemoNet)
        json.dump({'Schema': 2, 'Lists': [] if nocache else [{'Game': 'Quake 3 Arena', 'At': now, 'LeftOut': 12, 'Rows': rows}]}, f)
    lib = []
    for i, (title, key, app, client, ver) in enumerate(GAMES):
        lib.append({'Id': '00000000-0000-4000-8000-%012d' % (i + 1), 'Title': title, 'Path': '', 'GameKey': key, 'SteamAppId': app,
                    'ClientName': client, 'ClientRelease': ver if client else '', 'BuildVersion': ver if not client and ver else None,
                    'ExePath': '' if app else 'C:\\Games\\%s\\game.exe' % key, 'InstalledOn': '2026-11-27T12:00:00.0000000',
                    'Manual': True, 'Incomplete': False})
    if owner:
        root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
        with open(os.path.join(root, 'tests', 'golden', '08-library', 'games-list-rows', 'case.json'), encoding='utf-8') as f:
            entries = json.load(f)['input']['entries']
        lib = []
        for i, e in enumerate(entries):
            lib.append({'Id': '00000000-0000-4000-9000-%012d' % (i + 1), 'Title': e['title'], 'Path': '', 'GameKey': e['gameKey'],
                        'SteamAppId': e.get('steamApp', 0), 'ExePath': e.get('exe', '').replace('/', '\\'),
                        'LaunchOptions': e.get('options', ''), 'Listed': e.get('listed'), 'InstalledOn': '2026-11-27T12:00:00.0000000',
                        'Manual': True, 'Incomplete': False})
    with open(os.path.join(out, 'library.json'), 'w', encoding='utf-8') as f:
        json.dump(lib, f, indent=1)
    if history:
        # the design's Recent section: 2 hours ago, yesterday, 6 days ago (documentation addresses, never asked)
        at = datetime.datetime.now(datetime.timezone.utc)
        recent = [('Frag Fest #1', 'Quake 3 Arena', '203.0.113.10', 27960, 2), ('UT99 Facing Worlds', 'Unreal Tournament', '203.0.113.20', 7777, 26),
                  ('Clan war server', 'Quake 3 Arena', '203.0.113.30', 27960, 6 * 24 + 2)]
        hist = [{'Game': g, 'Host': h, 'Port': p, 'QPort': 0, 'Title': t,
                 'Last': (at - datetime.timedelta(hours=ago)).strftime('%Y-%m-%dT%H:%M:%S.000Z'), 'Count': 1} for t, g, h, p, ago in recent]
        with open(os.path.join(out, 'history.json'), 'w', encoding='utf-8') as f:
            json.dump(hist, f, indent=1)


if __name__ == '__main__':
    main()
