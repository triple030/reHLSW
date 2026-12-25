/// Program versions N.N.N (1 to 3, 1 to 3, 1 to 5 digits). Dart's `$` is the end of the input (16 X13).
final RegExp versionRx = RegExp(r'^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,5}$');

class Version implements Comparable<Version> {
  const Version(this.major, this.minor, this.patch);
  final int major, minor, patch;

  static Version? parse(String? s) {
    if (s == null || !versionRx.hasMatch(s)) return null;
    final p = s.split('.');
    return Version(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
  }

  static bool valid(String? s) => s != null && versionRx.hasMatch(s);

  @override
  int compareTo(Version o) =>
      major != o.major ? major.compareTo(o.major) : minor != o.minor ? minor.compareTo(o.minor) : patch.compareTo(o.patch);
  bool operator >(Version o) => compareTo(o) > 0;
  bool operator <(Version o) => compareTo(o) < 0;
  bool operator <=(Version o) => compareTo(o) <= 0;
  bool operator >=(Version o) => compareTo(o) >= 0;
  @override
  bool operator ==(Object o) => o is Version && compareTo(o) == 0;
  @override
  int get hashCode => Object.hash(major, minor, patch);
  @override
  String toString() => '$major.$minor.$patch';
}
