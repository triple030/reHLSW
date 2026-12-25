import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  test('16 X41 over the bound of hidden forms the oldest secrets go, the newest stay hidden in every form', () {
    final log = Log(fs: MemFs(), debug: false);
    final secrets = [for (var i = 100; i < 400; i++) 's$i x'];
    for (final s in secrets) {
      log.hide(s);
    }
    expect(log.hiddenForms, Log.maxForms);
    for (final s in secrets.skip(secrets.length - 200)) {
      for (final form in [s, uriEscape(s), formEncode(s), uriEscape(uriEscape(s))]) {
        expect(log.redact('<$form>'), '<****>', reason: form);
      }
    }
    expect(log.redact('<${secrets.first}>'), '<${secrets.first}>');
  });

  test('16 X40 a longer form is hidden before a shorter one inside it', () {
    final log = Log(fs: MemFs(), debug: false)
      ..hide('ab')
      ..hide('abcd');
    expect(log.redact('xabcdx'), 'x****x');
  });
}
