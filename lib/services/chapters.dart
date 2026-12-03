import '../models/game_group.dart';
import '../models/game_version.dart';
import 'scanner_service.dart' show compareVersionStrings;

/// Games that ship each chapter as its own game (#28): chapter 2 is its own
/// download and folder, not an update of chapter 1, and often reads chapter
/// 1's saves. Folder names alone can't tell those from games whose
/// "Episode 4" is just their next update, so the app never splits a game on
/// its own: it notices versions with different chapter numbers, says so,
/// and splits them when you say they're separate chapters. Games with
/// different names (Molly's Life 1 and 2) can be linked into one series by
/// hand.

final _chapter = RegExp(r'(?:^|[^a-z])(chapter|chap|ch|episode|ep|part|pt|season|book)[ _.\-]?(\d{1,3})(?![\d.])', caseSensitive: false);

/// The chapter number in a version string or folder name ("Chapter2",
/// "Ep 3", "Part_4"), and what's left of the version without it. Null when
/// there's none.
(int, String)? chapterOf(String s) {
  final m = _chapter.firstMatch(s);
  if (m == null) return null;
  final n = int.parse(m.group(2)!);
  final from = m.start + m.group(0)!.indexOf(m.group(1)!);
  final rest = (s.substring(0, from) + s.substring(m.end))
      .replaceAll(RegExp(r'^[\s_.\-]+|[\s_.\-]+$'), '')
      .replaceFirst(RegExp(r'^(?:version|ver|update)[\s_.\-]*', caseSensitive: false), '');
  return (n, rest);
}

/// The chapter of a version: from its version string, else its folder name.
int? versionChapter(GameVersion v) => (chapterOf(v.versionStr) ?? chapterOf(v.folderName))?.$1;

/// The different chapter numbers among [g]'s versions, in order.
List<int> chaptersIn(GameGroup g) => {for (final v in g.versions) ?versionChapter(v)}.toList()..sort();

/// [g]'s versions carry two or more chapter numbers: they may be separate
/// chapters rather than versions of one game.
bool looksEpisodic(GameGroup g) => chaptersIn(g).length >= 2;

/// The key a game split into chapters gives chapter [n].
String chapterKey(String baseKey, int n) => '$baseKey#ch$n';

/// For a chapter game's key, the game it was split from; else null.
String? splitFrom(String key) {
  final i = key.lastIndexOf('#ch');
  return i < 0 ? null : key.substring(0, i);
}

/// Splits each game in [episodic] (base keys you said are separate
/// chapters) into one game per chapter. A version with no chapter number
/// counts as chapter 1. Archives follow their own chapter number, else the
/// newest chapter.
List<GameGroup> splitChapters(List<GameGroup> groups, Set<String> episodic) {
  if (episodic.isEmpty) return groups;
  final out = <GameGroup>[];
  for (final g in groups) {
    if (!episodic.contains(g.baseKey) || g.versions.isEmpty) {
      out.add(g);
      continue;
    }
    final byChapter = <int, List<GameVersion>>{};
    for (final v in g.versions) {
      final c = chapterOf(v.versionStr);
      final n = c?.$1 ?? chapterOf(v.folderName)?.$1 ?? 1;
      byChapter.putIfAbsent(n, () => []).add(c == null ? v : v.copyWith(versionStr: c.$2));
    }
    final numbers = byChapter.keys.toList()..sort();
    for (final n in numbers) {
      final versions = byChapter[n]!..sort((a, b) => compareVersionStrings(a.versionStr, b.versionStr));
      out.add(
        GameGroup(
          baseKey: chapterKey(g.baseKey, n),
          displayName: g.displayName,
          chapter: n,
          versions: versions,
          archives: [
            for (final a in g.archives)
              if ((chapterOf(a.versionStr)?.$1 ?? numbers.last) == n) a,
          ],
        ),
      );
    }
  }
  return out;
}

/// The series [g] belongs to: a hand-made link first, else the game it was
/// split from. Null for a game in no series.
String? seriesOf(GameGroup g, Map<String, String> links) => links[g.baseKey] ?? splitFrom(g.baseKey);

/// The games in [series], by chapter (games linked by hand, without a
/// chapter number, in title order after them).
List<GameGroup> seriesGames(String series, List<GameGroup> groups, Map<String, String> links) {
  final games = [
    for (final g in groups)
      if (seriesOf(g, links) == series) g,
  ];
  int order(GameGroup g) => g.chapter ?? chapterOf(g.effectiveTitle)?.$1 ?? (g.latestVersion == null ? null : versionChapter(g.latestVersion!)) ?? 999;
  games.sort((a, b) {
    final c = order(a).compareTo(order(b));
    return c != 0 ? c : a.effectiveTitle.toLowerCase().compareTo(b.effectiveTitle.toLowerCase());
  });
  return games;
}
