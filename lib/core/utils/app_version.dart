/// Whether [latest] is a higher version than [current]. Versions are
/// compared part by part as numbers ("0.1.10" is newer than "0.1.9");
/// missing parts count as 0. Anything that isn't a version is never newer.
bool isNewerVersion(String latest, String current) {
  final a = _parts(latest);
  final b = _parts(current);
  if (a == null || b == null) return false;
  final length = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < length; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

List<int>? _parts(String version) {
  final parts = version.trim().split('.');
  final numbers = [for (final p in parts) int.tryParse(p)];
  if (numbers.isEmpty || numbers.contains(null)) return null;
  return numbers.cast<int>();
}
