import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));
  final jt = JoinTemplates(cat);
  final cod2 = cat.byKey('callofduty2')!;
  final params = GameOptions.paramsOf(jt, cod2);

  TemplateParam byName(String name) => params.firstWhere((p) => p.name == name);

  test('CoD2 parameter list uses verified dvars and excludes broken or non-existent dvars', () {
    expect(cat.problems, isEmpty);
    final allTokens = <String>[for (final p in params) ...p.values.map((v) => v.toLowerCase())];
    for (final forbidden in const <String>[
      'monkeytoy',
      'r_customwidth',
      'r_customheight',
      'r_noborder',
      'r_vsync',
      'm_rawinput',
      'raw_input',
    ]) {
      expect(allTokens, isNot(contains(forbidden)), reason: forbidden);
    }
    expect(byName('Enable console').values, ['+set', 'con_restricted', '0']);
    expect(byName('Raw mouse input (CoD2x)').values, ['+set', 'm_rinput', '1']);
    expect(byName('Desktop cursor in menu (CoD2x)').values, ['+set', 'm_useDesktopCursor', '1']);
    expect(byName('High process priority (CoD2x)').values, ['+set', 'com_priority', '2']);
    expect(byName('Hide server IP (CoD2x)').values, ['+set', 'cl_hideServerIp', '1']);
  });

  test('quoted multi-word CoD2 values toggle cleanly through paramOn, setParam, and launchSpec', () {
    final wide = byName('Widescreen 16:9');
    final hz = byName('Refresh rate 144 Hz');

    var opts = '+set com_introPlayed 1';
    expect(GameOptions.paramOn(wide, opts), isFalse);
    expect(GameOptions.paramOn(hz, opts), isFalse);

    opts = GameOptions.setParam(wide, opts, true, all: params);
    expect(opts, '+set com_introPlayed 1 +set r_aspectRatio "wide 16:9"');
    expect(GameOptions.paramOn(wide, opts), isTrue);

    opts = GameOptions.setParam(hz, opts, true, all: params);
    expect(opts, '+set com_introPlayed 1 +set r_aspectRatio "wide 16:9" +set r_displayRefresh "144 Hz"');
    expect(GameOptions.paramOn(wide, opts), isTrue);
    expect(GameOptions.paramOn(hz, opts), isTrue);

    final spec = launchSpec(
      JoinEntry(id: 'cod2', title: 'Call of Duty 2', gameKey: 'callofduty2', exe: r'C:\CoD2\CoD2MP_s.exe', launchOptions: opts),
      ['+connect', '198.51.100.10:28960'],
      windows: true,
    );
    expect(spec.args, <String>[
      '+set',
      'com_introPlayed',
      '1',
      '+set',
      'r_aspectRatio',
      'wide 16:9',
      '+set',
      'r_displayRefresh',
      '144 Hz',
      '+connect',
      '198.51.100.10:28960',
    ]);

    opts = GameOptions.setParam(wide, opts, false, all: params);
    expect(opts, '+set com_introPlayed 1 +set r_displayRefresh "144 Hz"');
    expect(GameOptions.paramOn(wide, opts), isFalse);
    expect(GameOptions.paramOn(hz, opts), isTrue);
  });

  test('mutually exclusive CoD2 options replace previous assignments cleanly', () {
    final res1080 = byName('Resolution 1920x1080');
    final res1440 = byName('Resolution 2560x1440');
    final dx9 = byName('DirectX 9 renderer');
    final dx7 = byName('DirectX 7 renderer');
    final fpsSimple = byName('Show FPS (Simple)');
    final fpsVerbose = byName('Show FPS (Verbose)');

    var opts = '+set cg_drawfps 1';
    opts = GameOptions.setParam(fpsSimple, opts, true, all: params);
    expect(opts, '+set cg_drawFPS Simple');
    opts = GameOptions.setParam(fpsVerbose, opts, true, all: params);
    expect(opts, '+set cg_drawFPS Verbose');
    expect(GameOptions.paramOn(fpsSimple, opts), isFalse);
    expect(GameOptions.paramOn(fpsVerbose, opts), isTrue);

    opts = GameOptions.setParam(res1080, opts, true, all: params);
    opts = GameOptions.setParam(res1440, opts, true, all: params);
    expect(GameOptions.paramOn(res1080, opts), isFalse);
    expect(GameOptions.paramOn(res1440, opts), isTrue);

    opts = GameOptions.setParam(dx9, opts, true, all: params);
    opts = GameOptions.setParam(dx7, opts, true, all: params);
    expect(GameOptions.paramOn(dx9, opts), isFalse);
    expect(GameOptions.paramOn(dx7, opts), isTrue);
  });
}
