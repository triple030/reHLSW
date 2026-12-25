// 02 rule 34a: the Version column of Quake 3 family servers from real version texts (a leading v, one
// letter after the number, a dash or underscore after it); Jedi Knight 2 1.02 and 1.04 told apart.
import 'package:rehlsw_core/src/query/q3.dart' show q3Version;
import 'package:test/test.dart';

void main() {
  String v(String version, String protocol) => q3Version({'version': version, 'protocol': protocol});

  test('version texts of today\'s servers', () {
    expect(v('JK2MP: v1.04mv linux-amd64 Feb 15 2018', '16'), '1.04 (P16)');
    expect(v('JK2MP: v1.02 linux-i386 Jan 1 2003', '15'), '1.02 (P15)');
    expect(v('JAmp: v1.0.1.0 linux-i386 Aug  2 2026', '26'), '1.0.1.0 (P26)');
    expect(v('(internal)JAmp: v1.0.0.0 linux-i386 Sep  9 2003', '25'), '1.0.0.0 (P25)');
    expect(v('VisionJK-MP: v0.2.9-dev.55 linux-x86_64 Nov 30 2026', '26'), '0.2.9 (P26)');
    expect(v('ET Legacy v2.80.2 linux-i386 May  8 2022', '84'), '2.80.2 (P84)');
    expect(v('SoF2Plus 1.00_gd9c42c0_csitems1_ATSEC3 linux-x86_64 Oct 14 2026', '2004'), '1.00 (P2004)');
    expect(v('SOF2MP V1.02x win-x86 21 Oct 2008', '2001'), '1.02x (P2001)');
    expect(v('Lilium Voyager HM 1.40_GIT_41a32534-2024-08-27 linux-x86_64 Dec 22 2024', '24'), '1.40 (P24)');
    expect(v('ioST:V HM v1.36 linux-x86_64 Aug 28 2006', '24'), '1.36 (P24)');
    expect(v('cMod HM v1.20 compatible', '24'), '1.20 (P24)');
  });

  test('unchanged: letters after the number, dashes, Quake 3 and its forks', () {
    expect(v('Q3 1.32c linux-i386 May  8 2006', '68'), '1.32c (P68)');
    expect(v('Wolf 1.41b-MP win-x86 May  8 2006', '60'), '1.41b (P60)');
    expect(v('iortcw 1.51c-MP win_mingw-x86 Mar 16 2019', '61'), '1.51c (P61)');
    expect(v('ET Legacy 2.86.0-CQB linux-i386 Oct  6 2026', '84'), '2.86.0 (P84)');
    expect(v('ioq3+oa 1.36_SVN1910M linux-x86_64 Dec 25 2011', '71'), '1.36 (P71)');
    expect(v('rtcw 1.x win-x86 Dec 18 2023', '57'), 'P57');
  });
}
