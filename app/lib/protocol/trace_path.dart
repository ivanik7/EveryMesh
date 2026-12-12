/// MeshCore trace paths: 1-byte repeater hashes, written as comma-separated
/// hex (`a1,b2,a1`) like the stock CLI `trace` command.
library;

/// Repeater hashes from a message's `via` field (comma-separated hex, in the
/// order the flood packet collected them: first = next to the sender, last =
/// the repeater we heard). Longer items keep their first byte. Returns an
/// empty list when nothing parses.
List<int> viaHashes(String via) {
  final out = <int>[];
  for (final part in via.split(RegExp(r'[,\s>]+'))) {
    var h = part.trim().toLowerCase();
    if (h.startsWith('0x')) h = h.substring(2);
    if (h.isEmpty || !RegExp(r'^[0-9a-f]+$').hasMatch(h)) return const [];
    out.add(int.parse(h.length > 2 ? h.substring(0, 2) : h, radix: 16));
  }
  return out;
}

/// Out-and-back route to [target] (its 1-byte hash), like stock
/// `trace a,b,t,b,a`. [viaAsReceived] is in flood order (sender side first),
/// so the way out from us is its reverse: via [x, y] (x next to the sender,
/// y next to us) gives [y, x, t, x, y]. No repeaters → [t].
List<int> meshCoreRoundTrip(List<int> viaAsReceived, int target) {
  final out = viaAsReceived.reversed.toList();
  return [...out, target & 0xFF, ...viaAsReceived];
}

/// `a1,b2,a1`.
String formatHashPath(List<int> path) => path.map((b) => (b & 0xFF).toRadixString(16).padLeft(2, '0')).join(',');

/// Parse user input (`a1, b2 a1`, `0xa1`); null when empty or any item is
/// not a 1-byte hex value. At most 64 hashes.
List<int>? parseHashPath(String text) {
  final parts = text.split(RegExp(r'[,;\s]+')).where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty || parts.length > 64) return null;
  final out = <int>[];
  for (var p in parts) {
    p = p.toLowerCase();
    if (p.startsWith('0x')) p = p.substring(2);
    if (!RegExp(r'^[0-9a-f]{1,2}$').hasMatch(p)) return null;
    out.add(int.parse(p, radix: 16));
  }
  return out;
}
