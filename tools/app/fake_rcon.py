"""Fake game servers with rcon on 127.0.0.1 for live checks of the rcon band (never a real server).

Usage: set REHLSW_RCON_PW, then python -I tools/app/fake_rcon.py [SECONDS]
  27960 UDP  Quake 3 (getstatus, getinfo, rcon)
  27015 UDP  GoldSrc (A2S_INFO, challenge rcon, live log to logaddress_add)
  27016 UDP + TCP  Source (A2S_INFO, TCP rcon, live log)
The password comes from REHLSW_RCON_PW (fallback LB_RCON_PW) only. Every command received is printed (the password never).
"""
import os
import socket
import struct
import sys
import threading
import time

HOST = '127.0.0.1'
FF = b'\xff\xff\xff\xff'
MAX = 65536

PLAYERS = [('Ben', 31, 28), ('Dana', 27, 35), ('Hex', 22, 52), ('Mynx', 19, 47), ('rawr', 17, 66)]
BANS = ['192.0.2.99']
MAPS = ['q3dm6', 'q3dm17', 'q3tourney4', 'ztn3tourney1', 'pro-q3tourney7', 'q3ctf4', 'q3dm13']


def log(*a):
    print(time.strftime('%H:%M:%S'), *a, flush=True)


def q3_status():
    lines = ['map: q3dm6', 'num score ping name            lastmsg address               qport  rate',
             '--- ----- ---- --------------- ------- --------------------- ------ -----']
    for i, (n, s, p) in enumerate(PLAYERS):
        lines.append('%3d %5d %4d %-15s %7d %-21s %6d %5d' % (i, s, p, n, 50 if n == 'Hex' else 0, '203.0.113.%d:27960' % (41 + 11 * i), 1234 + i * 977, 25000))
    return '\n'.join(lines) + '\n'


def hl_status(source):
    lines = ['hostname:  Retro CS Night', 'version : 1.1.2.7/Stdio 8684 secure' if not source else 'version : 9540945/24 9540945 secure',
             'map     :  de_dust2 at: 0 x, 0 y, 0 z', 'players : %d active (16 max)' % len(PLAYERS), '']
    if source:
        lines.append('# userid name uniqueid connected ping loss state rate adr')
        for i, (n, s, p) in enumerate(PLAYERS):
            lines.append('# %d "%s" [U:1:%d] 10:%02d %d 0 active 80000 192.0.2.%d:27005' % (i + 2, n, 4242 + i, i, p, 7 + i))
    else:
        lines.append('#      name userid uniqueid frag time ping loss adr')
        for i, (n, s, p) in enumerate(PLAYERS):
            lines.append('#%2d "%s" %d STEAM_0:1:%d %d 10:%02d %d 0 192.0.2.%d:27005' % (i + 1, n, i + 2, 4242 + i, s, i, p, 7 + i))
    return '\n'.join(lines) + '\n'


def answer(cmd, kind):
    """The text of one rcon command; changes the fake state like a server would."""
    c = cmd.strip()
    w = c.split(' ', 1)
    head, arg = w[0].lower(), (w[1] if len(w) > 1 else '').strip().strip('"')
    if head == 'status':
        return q3_status() if kind == 'q3' else hl_status(kind == 'source')
    if head == 'version':
        if kind == 'q3':
            return '"version" is:"ioq3 1.36_GIT linux-x86_64^7" default:"ioq3"\n'
        return 'Protocol version 48\nExe version 1.1.2.7/Stdio (cstrike)\nExe build: 13:13:29 Aug 29 2018 (8684)\n'
    if head in ('fdir', 'maps', 'dir'):
        return ''.join('maps/%s.bsp\n' % m for m in MAPS)
    if head in ('map', 'changelevel'):
        return '' if kind == 'q3' else 'Changing level to %s\n' % arg
    if head in ('kick', 'clientkick'):
        for p in list(PLAYERS):
            if p[0] == arg:
                PLAYERS.remove(p)
        return '%s was kicked\n' % arg
    if head == 'g_banips':
        return '"g_banIPs" is:"%s^7" default:""\n' % ' '.join(BANS)
    if head == 'listip':
        return ''.join('%s : permanent\n' % b for b in BANS if '.' in b)
    if head == 'listid':
        return ''.join('1 %s : permanent\n' % b for b in BANS if b.startswith('STEAM'))
    if head in ('addip', 'banid'):
        v = arg.split(' ')[-1]
        if v not in BANS:
            BANS.append(v)
        return ''
    if head in ('removeip', 'removeid'):
        if arg in BANS:
            BANS.remove(arg)
        return ''
    if head in ('writeip', 'writeid', 'say', 'log'):
        return ''
    if head in ('logaddress_add', 'logaddress_del'):
        return ''
    return 'Unknown command "%s"\n' % head


class LogSender:
    """Sends a scripted match to the address of logaddress_add (GoldSrc and Source), one line a second."""

    def __init__(self, sock):
        self.sock = sock
        self.to = None
        threading.Thread(target=self.run, daemon=True).start()

    def set(self, cmd):
        w = cmd.split()
        if len(w) >= 3 and w[0] == 'logaddress_add':
            self.to = (w[1], int(w[2]))
            log('log to', self.to)
        elif w and w[0] == 'logaddress_del':
            self.to = None

    def run(self):
        script = ['Started map "de_dust2" (CRC "-1")', 'World triggered "Round_Start"']
        n = 0
        while True:
            time.sleep(1)
            if not self.to:
                n = 0
                continue
            if n < len(script):
                line = script[n]
            else:
                ia, ib = n % len(PLAYERS), (n + 2) % len(PLAYERS)
                a, b = PLAYERS[ia], PLAYERS[ib]
                ta, tb = ('CT', 'TERRORIST') if ia % 2 else ('TERRORIST', 'CT')
                line = '"%s<%d><STEAM_0:1:%d><%s>" killed "%s<%d><STEAM_0:1:%d><%s>" with "ak47"' % (
                    a[0], ia + 2, 4242 + ia, ta, b[0], ib + 2, 4242 + ib, tb)
            t = time.strftime('%m/%d/%Y - %H:%M:%S')
            self.sock.sendto(FF + ('log L %s: %s\n' % (t, line)).encode('latin-1') + b'\x00', self.to)
            n += 1


def a2s_info(name, folder, game, appid, version):
    return (FF + b'I' + bytes([17]) + name.encode() + b'\0' + b'de_dust2\0' + folder.encode() + b'\0' + game.encode() + b'\0' +
            struct.pack('<H', appid) + bytes([len(PLAYERS), 16, 0]) + b'dl' + bytes([0, 0]) + version.encode() + b'\0')


def udp_q3(pw):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind((HOST, 27960))
    while True:
        d, a = s.recvfrom(MAX)
        if not d.startswith(FF):
            continue
        t = d[4:].decode('latin-1')
        if t.startswith('getstatus'):
            info = '\\sv_hostname\\^1Red^7 Rail Arena\\mapname\\q3dm6\\sv_maxclients\\16\\g_gametype\\1\\version\\ioq3 1.36_GIT\\protocol\\68'
            pl = ''.join('%d %d "%s"\n' % (s_, p, n) for n, s_, p in PLAYERS)
            s.sendto(FF + ('statusResponse\n%s\n%s' % (info, pl)).encode('latin-1'), a)
        elif t.startswith('getinfo'):
            ch = t[8:].strip()
            s.sendto(FF + ('infoResponse\n\\challenge\\%s\\hostname\\^1Red^7 Rail Arena\\mapname\\q3dm6\\clients\\%d\\sv_maxclients\\16\\gametype\\1\\protocol\\68' % (ch, len(PLAYERS))).encode('latin-1'), a)
        elif t.startswith('rcon '):
            rest = t[5:]
            if not rest.startswith(pw + ' '):
                log('q3 rcon: bad password')
                s.sendto(FF + b'print\nBad rconpassword.\n', a)
                continue
            cmd = rest[len(pw) + 1:]
            log('q3 rcon:', cmd)
            out = answer(cmd, 'q3')
            if out:
                s.sendto(FF + b'print\n' + out.encode('latin-1'), a)


def udp_hl(pw, port, kind):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind((HOST, port))
    logs = LogSender(s)
    chal = '371945'
    name = 'Retro CS Night' if kind == 'hl' else 'Source Fragfest'
    while True:
        d, a = s.recvfrom(MAX)
        if not d.startswith(FF):
            continue
        t = d[4:]
        if t.startswith(b'TSource Engine Query'):
            if kind == 'hl':
                s.sendto(a2s_info(name, 'cstrike', 'Counter-Strike', 10, '1.1.2.7/Stdio'), a)
            else:
                s.sendto(a2s_info(name, 'cstrike', 'Counter-Strike: Source', 240, '9540945'), a)
        elif t[:1] in (b'U', b'V'):
            if t[1:5] in (b'\xff\xff\xff\xff', b'\x00\x00\x00\x00') or len(t) < 5:
                s.sendto(FF + b'A' + b'\x01\x02\x03\x04', a)
            elif t[:1] == b'U':
                body = b''.join(bytes([i]) + n.encode() + b'\0' + struct.pack('<if', sc, 600.0) for i, (n, sc, p) in enumerate(PLAYERS))
                s.sendto(FF + b'D' + bytes([len(PLAYERS)]) + body, a)
            else:
                s.sendto(FF + b'E' + struct.pack('<H', 1) + b'mp_timelimit\x0030\x00', a)
        elif kind == 'hl' and t.startswith(b'challenge rcon'):
            s.sendto(FF + ('challenge rcon %s\n' % chal).encode(), a)
        elif kind == 'hl' and t.startswith(b'rcon '):
            line = t[5:].decode('latin-1').rstrip('\n')
            want = '%s "%s" ' % (chal, pw)
            if not line.startswith(want):
                log('hl rcon: bad password or challenge')
                s.sendto(FF + b'lBad rcon_password.\n\x00', a)
                continue
            cmd = line[len(want):]
            log('hl rcon:', cmd)
            for one in cmd.split('\n'):
                logs.set(one)
            out = answer(cmd, 'hl')
            if out:
                s.sendto(FF + b'l' + out.encode('latin-1') + b'\x00', a)


def tcp_source(pw, port):
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((HOST, port))
    srv.listen(4)
    udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    logs = LogSender(udp)
    while True:
        c, _ = srv.accept()
        threading.Thread(target=source_conn, args=(c, pw, logs), daemon=True).start()


def pkt(i, typ, body):
    b = body.encode('utf-8')
    return struct.pack('<iii', 10 + len(b), i, typ) + b + b'\0\0'


def source_conn(c, pw, logs):
    buf = b''
    authed = False
    c.settimeout(600)
    try:
        while True:
            d = c.recv(MAX)
            if not d:
                return
            buf += d
            if len(buf) > 4 * MAX:
                return
            while len(buf) >= 4:
                size = struct.unpack('<i', buf[:4])[0]
                if size < 10 or size > MAX:
                    return
                if len(buf) < 4 + size:
                    break
                i, typ = struct.unpack('<ii', buf[4:12])
                body = buf[12:4 + size - 2].decode('utf-8', 'replace')
                buf = buf[4 + size:]
                if typ == 3:
                    authed = body == pw
                    log('source login', 'ok' if authed else 'bad password')
                    c.sendall(pkt(i, 0, '') + pkt(i if authed else -1, 2, ''))
                elif typ == 2 and authed:
                    log('source rcon:', body)
                    logs.set(body)
                    c.sendall(pkt(i, 0, answer(body, 'source')))
                elif typ == 0:
                    c.sendall(pkt(i, 0, ''))
    except OSError:
        return
    finally:
        c.close()


def main():
    pw = os.environ.get('REHLSW_RCON_PW') or os.environ.get('LB_RCON_PW') or ''
    if not pw or '"' in pw or ' ' in pw:
        sys.exit('set REHLSW_RCON_PW (no quotes or blanks)')
    secs = int(sys.argv[1]) if len(sys.argv) > 1 else 600
    for f, a in ((udp_q3, (pw,)), (udp_hl, (pw, 27015, 'hl')), (udp_hl, (pw, 27016, 'source')), (tcp_source, (pw, 27016))):
        threading.Thread(target=f, args=a, daemon=True).start()
    log('fake rcon servers on %s: 27960 Q3, 27015 GoldSrc, 27016 Source; %d s' % (HOST, secs))
    time.sleep(secs)


if __name__ == '__main__':
    main()
