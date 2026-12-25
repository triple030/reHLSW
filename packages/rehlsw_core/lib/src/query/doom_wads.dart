/// The IWAD a Doom server names (03 rule 20d): Doom or Doom II, or another game on a Doom engine.
library;

const Set<String> _doom = {'doom', 'doom1', 'doomu', 'freedoom1'};
const Set<String> _doom2 = {'doom2', 'doom2f', 'plutonia', 'tnt', 'freedoom2', 'freedm'};

const Set<String> _types = {'wad', 'iwad', 'ipk3', 'ipk7', 'pk3', 'pk7', 'pke', 'zip'};

String _stem(String iwad) {
  final s = iwad.trim().toLowerCase();
  final slash = s.lastIndexOf(RegExp(r'[/\\]'));
  final f = slash >= 0 ? s.substring(slash + 1) : s;
  // the file type of an IWAD (GZDoom and Zandronum load .wad, .iwad, .ipk3, .ipk7, .pk3, .pk7, .zip)
  final dot = f.lastIndexOf('.');
  return dot > 0 && _types.contains(f.substring(dot + 1)) ? f.substring(0, dot) : f;
}

/// "doom", "doom2", or "" for another IWAD or none.
String doomKeyOfIwad(String iwad) {
  final s = _stem(iwad);
  return _doom.contains(s) ? 'doom' : (_doom2.contains(s) ? 'doom2' : '');
}

/// The mod folder of a server on another IWAD (Heretic, Chex Quest, Mega Man 8-bit Deathmatch): the IWAD without
/// its file type, lower case, letters, digits, `_` and `-` only, 32 at most; "" for a Doom IWAD or none.
String doomConversionOf(String iwad) {
  if (iwad.trim().isEmpty || doomKeyOfIwad(iwad).isNotEmpty) return '';
  final s = _stem(iwad).replaceAll(RegExp(r'[^a-z0-9_\-]'), '');
  return s.length > 32 ? s.substring(0, 32) : s;
}
