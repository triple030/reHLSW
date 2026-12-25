"""A big servers.cache.json for start and save measurements (docs/perf): LISTS games of ROWS made-up rows each, shaped like
a real Counter-Strike scan (names, maps, versions); addresses from the documentation ranges, nothing real.
Usage: python -I tools/perf/cache_fixture.py OUT.json [LISTS=16] [ROWS=4000]
"""
import datetime
import json
import os
import random
import re
import sys

root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
out = sys.argv[1]
lists = int(sys.argv[2]) if len(sys.argv) > 2 else 16
rows = int(sys.argv[3]) if len(sys.argv) > 3 else 4000
titles = []
for f in sorted(os.listdir(os.path.join(root, 'data', 'games'))):
    if f.startswith('_') or not f.endswith('.yml'):
        continue
    with open(os.path.join(root, 'data', 'games', f), encoding='utf-8') as h:
        m = re.search(r'^    title: (.+)$', h.read(), re.M)
    if m:
        titles.append(m.group(1).strip())
rnd = random.Random(7)
now = datetime.datetime.now(datetime.timezone.utc)
maps = ['de_dust2', 'de_inferno', 'cs_office', 'fy_snow', 'aim_map', 'de_nuke', 'q3dm17', 'ctf_2fort']
out_lists = []
for li, game in enumerate(titles[:lists]):
    rr = []
    for i in range(rows):
        rr.append({'name': 'Server %d of %s | %s | 24/7 public' % (i + 1, game, maps[i % len(maps)]), 'game': game,
                   'players': rnd.randint(0, 32), 'max': 32, 'map': maps[i % len(maps)],
                   'host': '198.51.%d.%d' % ((i // 250) % 256, 1 + i % 250), 'port': 27015 + li, 'password': i % 13 == 0,
                   'folder': 'cstrike', 'proto': 47, 'mode': '', 'queryPort': 27015 + li, 'bots': 0,
                   'version': '1.1.2.0 (P47)', 'desc': '', 'appId': 0, 'noExtra': True, 'pingMs': rnd.randint(10, 300)})
    at = (now - datetime.timedelta(minutes=li)).strftime('%Y-%m-%dT%H:%M:%S.000Z')
    out_lists.append({'Game': game, 'At': at, 'LeftOut': 0, 'Rows': rr})
with open(out, 'w', encoding='utf-8') as h:
    json.dump({'Schema': 2, 'Lists': out_lists}, h)
print(out, os.path.getsize(out), 'bytes', len(out_lists), 'lists')
