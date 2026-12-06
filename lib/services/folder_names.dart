// Reading a game's title and version from a folder or archive name. Plain
// Dart (no Flutter), so tools can run it with `dart run`.

// ── Name Parsing ──────────────────────────────────────────────────────────────

const _platformSuffixes = {
  'pc', 'win', 'windows', 'linux', 'mac',
  'standard', 'free', 'cracked', 'official',
  'ultra', 'compressed', 'public', 'release', 'market',
};

// Matches version suffixes in folder names. Chapter/Episode keep a number that
// follows a separator ("Chapter-1") without swallowing a platform tag after it
// ("Episode-10-pc" → "Episode-10"). A space also separates a version, but only
// a dotted one ("New in City 0.3.3", "BBUltimate v0.11") so titles like
// "Persona 4" or "Cyberpunk 2077" keep their numbers.
final _versionRe = RegExp(
  r'(?:[-_]|\s(?=(?:v?\.?|a\.)\d+\.\d))'
  r'(v\.?\d[\w.]*|a\.\d[\w.]*|\d+\.\d[\w.]*|\d{3,}|Demo|DEMO|demo'
  r'|Chapter[-_]?\d[\w.]*|Chapter\w*|Day\d+[\w_]*|Act\.[\w.]+|Final|FINAL'
  r'|VER_[\w.]+|Vers\.[\w.]+|Episode[-_]?\d[\w.]*|Episode\w*)'
  r'(?:[-_\s].+)?$',
  caseSensitive: false,
);

List<String> _stripPlatform(List<String> tokens) {
  while (tokens.isNotEmpty &&
      _platformSuffixes.contains(tokens.last.toLowerCase())) {
    tokens.removeLast();
  }
  return tokens;
}

String camelSplit(String s) {
  s = s.replaceAll(RegExp(r'[-_]+'), ' ');
  s = s.replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}');
  // A capital that starts a new word after another capital:
  // "AFamily" → "A Family", "HTMLGame" → "HTML Game".
  s = s.replaceAllMapped(RegExp(r'([A-Z])([A-Z][a-z])'), (m) => '${m[1]} ${m[2]}');
  return s.replaceAll(RegExp(r' {2,}'), ' ').trim();
}

/// Returns (baseKey, versionStr, displayName)
(String, String, String) parseFolderName(String name) {
  final (tokens, versionStr) = folderNameParts(name);
  final baseForDisplay = tokens.join(' ');
  final displayName = camelSplit(baseForDisplay);
  final baseKey = titleKey(tokens);
  return (baseKey, versionStr, displayName.isNotEmpty ? displayName : name);
}

/// Title tokens (platform tags stripped) and version string of a folder or
/// archive name — the raw parts behind [parseFolderName].
(List<String>, String) folderNameParts(String name) {
  // Strip leading bracket groups like "[Completed]"
  final nameClean = name.replaceAll(RegExp(r'^\[[^\]]+\]\s*'), '');
  final m = _versionRe.firstMatch(nameClean);
  var versionStr = '';
  var baseRaw = nameClean;
  if (m != null) {
    versionStr = m.group(1) ?? '';
    baseRaw = nameClean.substring(0, m.start);
  }
  // "_" is a word character, so "v0.4.8_Win" arrives with its platform tag
  // attached ("-Win" is split off by the regex) — drop trailing platform/junk
  // words the same way the title does.
  if (versionStr.contains('_')) {
    final parts = _stripPlatform(versionStr.split('_'));
    if (parts.isNotEmpty) versionStr = parts.join('_');
  }
  var tokens = baseRaw.split(RegExp(r'[-_\s]+')).where((t) => t.isNotEmpty).toList();
  tokens = _stripPlatform(tokens);
  if (versionStr.isEmpty) tokens = _stripPlatform(tokens);
  return (tokens, versionStr);
}

String titleKey(List<String> tokens) =>
    tokens.join(' ').replaceAll(RegExp(r'[-_\s]+'), '').toLowerCase();
