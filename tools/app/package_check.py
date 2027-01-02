"""Checks a Windows release folder before it ships (14 U46 to U49): imports, files, paths, version; --pack: the packed folder and its zip.

python -I tools/app/package_check.py RELEASE_DIR [--repo REPO] [--pack [--zip NAME]]
Exit 1 on any failure. The pdb is reported, not failed (it holds build paths by nature).
"""
import os
import re
import struct
import zipfile
import sys

# DLLs every Windows 10 and 11 (x64) has in System32; api-ms-win-* sets are part of the system (UCRT in-box since 10).
SYSTEM = {
    'kernel32.dll', 'user32.dll', 'gdi32.dll', 'advapi32.dll', 'shell32.dll', 'ole32.dll', 'oleaut32.dll', 'dwmapi.dll',
    'dbghelp.dll', 'iphlpapi.dll', 'psapi.dll', 'shlwapi.dll', 'rpcrt4.dll', 'winmm.dll', 'ws2_32.dll', 'imm32.dll',
    'opengl32.dll', 'bcrypt.dll', 'ntdll.dll', 'crypt32.dll', 'uiautomationcore.dll', 'oleacc.dll', 'propsys.dll',
    'dxgi.dll', 'd3d11.dll', 'd3d9.dll', 'comctl32.dll', 'comdlg32.dll', 'version.dll', 'uxtheme.dll', 'ucrtbase.dll',
    'secur32.dll', 'userenv.dll', 'wininet.dll', 'winhttp.dll', 'dnsapi.dll', 'setupapi.dll', 'shcore.dll', 'netapi32.dll',
}
NEEDED = ['rehlsw.exe', 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin',
          'data/flutter_assets/NOTICES.Z', 'data/shipped/games/index.yml', 'data/shipped/lang/_template.txt',
          'data/shipped/mapshots/wardogs/bakurani.jpg', 'data/shipped/mapshots/wardogs/bakurani_dayclear.jpg',
          'data/shipped/mapshots/wardogs/bakurani_dayearlyclear.jpg', 'data/shipped/mapshots/wardogs/bakurani_daylateclear.jpg',
          'data/shipped/mapshots/wardogs/bakurani_daylategray.jpg', 'data/shipped/mapshots/wardogs/bakurani_daylaterain.jpg',
          'data/shipped/mapshots/wardogs/ozeti.jpg', 'data/shipped/mapshots/wardogs/ozeti_dayclear.jpg',
          'data/shipped/mapshots/wardogs/ozeti_dayearlyclear.jpg', 'data/shipped/mapshots/wardogs/ozeti_daylateclear.jpg',
          'data/shipped/mapshots/wardogs/ozeti_daylategray.jpg', 'data/shipped/mapshots/wardogs/ozeti_daylaterain.jpg',
          'data/shipped/mapshots/wardogs/sabatulo.jpg', 'data/shipped/mapshots/wardogs/sabatulo_dayclear.jpg',
          'data/shipped/mapshots/wardogs/sabatulo_dayearlyclear.jpg', 'data/shipped/mapshots/wardogs/sabatulo_daylateclear.jpg',
          'data/shipped/mapshots/wardogs/sabatulo_daylategray.jpg', 'data/shipped/mapshots/wardogs/sabatulo_daylaterain.jpg',
          'data/shipped/mapshots/wardogs/zestafona.jpg', 'data/shipped/mapshots/wardogs/zestafona_dayclear.jpg',
          'data/shipped/mapshots/wardogs/zestafona_dayearlyclear.jpg', 'data/shipped/mapshots/wardogs/zestafona_daylateclear.jpg',
          'data/shipped/mapshots/wardogs/zestafona_daylategray.jpg', 'data/shipped/mapshots/wardogs/zestafona_daylaterain.jpg']
APP_SO_WARN_MB = 14.0
APP_SO_MAX_MB = 15.0
FORBIDDEN = re.compile(r'(?i)(^|/)(settings\.json|library\.json|servers\.cache\.json|instance\.lock|\.env|errors\.log|'
                       r'[^/]*\.(pem|key|pfx|p12|ilk|exp|lib|obj|iobj|ipdb|old)|(test|tests|fixtures?|crash|logs|profile)/.*)$')
USERPATH = [re.compile(rb'(?i)[a-z]:[\\/]users[\\/][a-z0-9_.-]+'),
            re.compile(rb'(?i)[a-z]\x00:\x00[\\/]\x00u\x00s\x00e\x00r\x00s\x00[\\/]\x00')]


def pe_imports(path):
    """Names of the DLLs a PE file imports (import table only)."""
    with open(path, 'rb') as fh:
        b = fh.read()
    if len(b) < 0x40:
        return []
    pe = struct.unpack_from('<I', b, 0x3C)[0]
    if pe + 24 > len(b) or b[pe:pe + 4] != b'PE\0\0':
        return []
    nsec = struct.unpack_from('<H', b, pe + 6)[0]
    optsize = struct.unpack_from('<H', b, pe + 20)[0]
    opt = pe + 24
    if opt + optsize > len(b):
        return []
    magic = struct.unpack_from('<H', b, opt)[0]
    dd = opt + (112 if magic == 0x20B else 96)
    if dd + 12 > len(b):
        return []
    imp_rva = struct.unpack_from('<I', b, dd + 8)[0]
    if imp_rva == 0:
        return []
    secs = [struct.unpack_from('<8sIIII', b, opt + optsize + 40 * i) for i in range(nsec)]

    def off(rva):
        for _, vsize, va, rsize, raw in secs:
            if va <= rva < va + max(vsize, rsize):
                return rva - va + raw
        raise ValueError('rva outside the sections')

    out = []
    p = off(imp_rva)
    while p + 20 <= len(b):
        name_rva = struct.unpack_from('<I', b, p + 12)[0]
        if name_rva == 0:
            break
        o = off(name_rva)
        end = b.find(b'\0', o)
        if end < 0:
            break
        out.append(b[o:end].decode('ascii', errors='replace'))
        p += 20
    return out


def version_value(path, name):
    """A string of the version resource (FileVersion, ProductName ...), or None."""
    with open(path, 'rb') as fh:
        b = fh.read()
    key = name.encode('utf-16le') + b'\0\0'
    i = b.find(key)
    if i < 0:
        return None
    i += len(key)
    while i % 4:
        i += 1
    j = i
    while j + 2 <= len(b) and b[j:j + 2] != b'\0\0':
        j += 2
    if j + 2 > len(b):
        return None
    return b[i:j].decode('utf-16le', errors='replace')


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 2
    rel = args[0]
    if '--repo' in args:
        idx = args.index('--repo')
        if idx + 1 >= len(args):
            print('FAIL: --repo requires a path')
            return 2
        repo = args[idx + 1]
    else:
        repo = os.path.join(os.path.dirname(__file__), '..', '..')
    fails, notes = [], []
    files = []
    for d, _, fs in os.walk(rel):
        for f in fs:
            files.append(os.path.relpath(os.path.join(d, f), rel).replace('\\', '/'))
    have = {f.lower() for f in files}
    for n in NEEDED:
        if n.lower() not in have:
            fails.append('missing: ' + n)
    for f in files:
        if FORBIDDEN.search(f):
            fails.append('must not ship: ' + f)
    if '--pack' in args:
        # the packed folder (14 U49): README.txt, LICENSE.txt, TRADEMARKS.md, LICENSES/, no pdb, no portable profile
        for doc in (
            'README.txt',
            'LICENSE.txt',
            'TRADEMARKS.md',
            'LICENSES/THIRD-PARTY-NOTICES.md',
            'LICENSES/GPL-2.0.txt',
            'LICENSES/GPL-3.0.txt',
            'LICENSES/LGPL-2.1.txt',
            'LICENSES/LGPL-3.0.txt',
            'LICENSES/Bitstream-Vera.txt',
            'LICENSES/Apache-2.0.txt',
            'LICENSES/MIT.txt',
        ):
            if doc.lower() not in have:
                fails.append('missing: ' + doc)
        for stale in ('LICENSE', 'THIRD-PARTY-NOTICES.md', 'native_assets.json'):
            if stale.lower() in have:
                fails.append('must not ship at root: ' + stale)
        for f in files:
            if f.lower().endswith('.pdb') or f.lower().startswith('data/user/'):
                fails.append('must not ship in the pack: ' + f)
        parent = os.path.dirname(os.path.abspath(rel))
        # --zip NAME: this version's zip (other versions may lie beside it)
        named = None
        if '--zip' in args:
            idx = args.index('--zip')
            if idx + 1 >= len(args):
                print('FAIL: --zip requires a file name')
                return 2
            named = args[idx + 1]
        if named:
            zips = [named] if os.path.exists(os.path.join(parent, named)) else []
        else:
            zips = [z for z in os.listdir(parent) if z.endswith('-win-x64.zip')]
        if len(zips) != 1:
            fails.append(f'one zip beside the folder expected ({named or "any version"}), found {zips}')
        else:
            with zipfile.ZipFile(os.path.join(parent, zips[0])) as z:
                raw_names = [info.orig_filename for info in z.infolist()]
                bad_sep = [n for n in raw_names if '\\' in n]
                if bad_sep:
                    fails.append(f'zip contains backslash entry names: {len(bad_sep)}, e.g. {bad_sep[:3]}')
                inside = {n for n in raw_names if not n.endswith('/')}  # a backslash name differs: other unzip tools break
            want = {os.path.basename(os.path.abspath(rel)) + '/' + f for f in files}
            if inside != want:
                fails.append(f'zip differs from the folder: {len(inside ^ want)} names, e.g. {sorted(inside ^ want)[:3]}')
    for f in files:
        if f.lower().endswith(('.exe', '.dll')):
            for dll in pe_imports(os.path.join(rel, f)):
                low = dll.lower()
                if low in SYSTEM or low.startswith(('api-ms-win-', 'ext-ms-win-')) or low in have:
                    continue
                fails.append(f'{f} imports {dll}: not in the folder, not part of Windows')
    for f in files:
        with open(os.path.join(rel, f), 'rb') as fh:
            b = fh.read()
        if any(rx.search(b) for rx in USERPATH):
            (notes if f.lower().endswith('.pdb') else fails).append('build path inside: ' + f)
    with open(os.path.join(repo, 'app', 'lib', 'core', 'version.dart'), encoding='utf-8') as fh:
        env = fh.read()
    m_app = re.search(r"appVersion = '([0-9.]+)'", env)
    app_v = m_app.group(1) if m_app else None
    with open(os.path.join(repo, 'app', 'pubspec.yaml'), encoding='utf-8') as fh:
        pub = fh.read()
    m_pub = re.search(r'(?m)^version: ([0-9.]+)', pub)
    pub_v = m_pub.group(1) if m_pub else None
    exe = os.path.join(rel, 'rehlsw.exe')
    exe_v = version_value(exe, 'FileVersion') if os.path.exists(exe) else None
    if not (app_v and pub_v and app_v == pub_v and exe_v and exe_v.split('+')[0] == app_v):
        fails.append(f'versions differ: version.dart {app_v}, pubspec {pub_v}, rehlsw.exe {exe_v}')
    if os.path.exists(exe):
        for name, want in (('ProductName', 'reHLSW'), ('FileDescription', 'reHLSW')):
            got = version_value(exe, name)
            if got != want:
                fails.append(f'rehlsw.exe {name} is {got!r}, not {want!r}')
        legal = version_value(exe, 'LegalCopyright') or ''
        if 'AGPL' not in legal:
            fails.append(f'rehlsw.exe LegalCopyright does not name the AGPL: {legal!r}')
    app_so = os.path.join(rel, 'data', 'app.so')
    if os.path.exists(app_so):
        app_so_mb = os.path.getsize(app_so) / 1048576
        notes.append(f'data/app.so: {app_so_mb:.2f} MB')
        if app_so_mb > APP_SO_MAX_MB:
            fails.append(f'data/app.so is {app_so_mb:.2f} MB (exceeds {APP_SO_MAX_MB:.1f} MB budget)')
        elif app_so_mb > APP_SO_WARN_MB:
            notes.append(f'warning: data/app.so is {app_so_mb:.2f} MB (near {APP_SO_MAX_MB:.1f} MB budget)')
    size = sum(os.path.getsize(os.path.join(rel, f)) for f in files)
    notes.append(f'{len(files)} files, {size / 1048576:.1f} MB, version {app_v}')
    for n in notes:
        print('note:', n)
    for f in fails:
        print('FAIL:', f)
    print('package check:', 'failed' if fails else 'passed')
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
