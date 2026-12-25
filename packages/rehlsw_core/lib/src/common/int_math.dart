/// Whole number steps that stay exact where an int is a JS number: 53 bits, and 32 for the bit operators.
library;

/// One FNV-1a step, 32 bit: `(h ^ v) * 0x01000193`. In two halves, as the whole product needs 57 bits.
@pragma('vm:prefer-inline')
int fnv32(int h, int v) {
  final x = h ^ v;
  return (((x & 0xFFFF) * 0x01000193) + ((((x >>> 16) * 0x01000193) & 0xFFFF) << 16)) & 0xFFFFFFFF;
}

/// [n] with the low 7 bits of [b] put in at bit [shift] (0 to 28), where [n] has none yet: one byte of a variable
/// length number. A plain `<<` loses what goes past 32 bit on the web, so a broken long number would look short.
@pragma('vm:prefer-inline')
int addBits7(int n, int b, int shift) => n + (b & 0x7F) * (1 << shift);
