// Cleaning the name a game's files give it into the name it's known by, with
// every change listed so the owner can see what was done (#74). Plain Dart.
import 'folder_names.dart' show camelSplit;

/// [title] without a version stuck to its end, when it's one of [versions]
/// (the game's own, the folder's): some games name themselves "The Beauty
/// Field.4.2b" or "Game v0.3". The version may be written without its leading
/// "0." ("4.2b" for 0.4.2b). Only a version with a dot, or one written with a
/// "v", is taken off: "My Game 2" keeps its 2 whatever the version.
String titleWithoutVersion(String title, Iterable<String?> versions) {
  for (final v in versions) {
    final bare = (v ?? '').trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');
    if (bare.isEmpty) continue;
    final forms = {bare, if (bare.startsWith('0.')) bare.substring(2)};
    for (final f in forms) {
      final m = RegExp(r'[\s._-]+(v?)' + RegExp.escape(f) + r'$', caseSensitive: false).firstMatch(title);
      if (m == null || (!f.contains('.') && m.group(1)!.isEmpty)) continue;
      final rest = title.substring(0, m.start).trim();
      if (rest.length >= 2) return rest;
    }
  }
  return title;
}

/// Whether [name] looks like a short form rather than a name: one word of
/// 2 to 6 letters and digits with at least two capitals, mostly capitals or
/// with a digit (AOSM, H4H, LbtW, MNDLsr), not a word like "Kruz". A word
/// of 6 written in capitals with vowels in it (DESIRE) is a word.
bool looksAbbreviated(String name) {
  final n = name.trim();
  if (!RegExp(r'^[A-Za-z0-9]{2,6}$').hasMatch(n)) return false;
  final caps = RegExp(r'[A-Z]').allMatches(n).length;
  final letters = RegExp(r'[A-Za-z]').allMatches(n).length;
  if (n.length == 6 && RegExp(r'[aeiouy]', caseSensitive: false).allMatches(n).length >= 2) return false;
  return caps >= 2 && (caps * 2 >= letters || RegExp(r'\d').hasMatch(n));
}


/// A cleaned name and what was done to get it ("version removed",
/// "removed \"- beta\"").
typedef CleanedTitle = ({String title, List<String> changes});

String _squash(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

const _months = 'january|february|march|april|may|june|july|august|september|october|november|december'
    '|jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|nov|dec';
const _numberWord = r'(?:\d+|one|two|three|four|five|six|seven|eight|nine|ten|i{1,3}|iv|v|vi{0,3})';

/// A part of a dashed name that isn't the name: a release word, a date, a
/// studio, a day, season or chapter, a short form with a number ("HNY 2026").
bool _noiseSegment(String s) {
  final t = s.trim();
  return RegExp(r'^(alpha|beta|demo|final|public|patreon|release|preview|early access|rc\d*)( (build|version|edition))?$',
              caseSensitive: false)
          .hasMatch(t) ||
      RegExp('^(?:$_months)' r'[ .-]?\d{2,4}$', caseSensitive: false).hasMatch(t) ||
      RegExp(r'^\d{4}$').hasMatch(t) ||
      RegExp(r'\b(games|studios?|productions?|team|entertainment|interactive)$', caseSensitive: false).hasMatch(t) ||
      RegExp(r'^(?:day|season|chapter|ch|part|pt|episode|ep|act|book|vol(?:ume)?)\.? ?' '$_numberWord' r'([ .]\w+)*$',
              caseSensitive: false)
          .hasMatch(t) ||
      RegExp(r'^v?\d+(\.\d+)+\w*$', caseSensitive: false).hasMatch(t) ||
      RegExp(r'^[A-Z0-9]{2,6} \d{2,4}$').hasMatch(t);
}

/// The name a game's files give it ([raw]), cleaned: versions, release words,
/// dates, studios, seasons and chapters come off, and a name written as one
/// word is split. [folderTitle] (the folder name, read as the app reads it)
/// decides which part of a dashed name is the name, and whether "by
/// Someone" is part of it. [versions] are the game's own and the folder's.
CleanedTitle cleanTitle(String raw, {String folderTitle = '', Iterable<String?> versions = const []}) {
  final changes = <String>[];
  var t = raw.trim();
  final folder = _squash(folderTitle);
  void take(String next, String change) {
    // A cut leaves no dangling colon or dash ("Forbidden Thoughts:").
    next = next.trim().replaceFirst(RegExp(r'\s*[:\-–—,|]+$'), '').trim();
    if (next.length < 2 || next == t) return;
    t = next;
    changes.add(change);
  }

  // The version the app knows, then any with a "v" or a dot, with a release
  // word after it ("v0.95 Beta"). "2.0" stays a 2 when the folder says 2.
  take(titleWithoutVersion(t, versions), 'version removed');
  final point0 = RegExp(r'\s(\d+)\.0+$').firstMatch(t);
  if (point0 != null && folder.endsWith(point0[1]!)) {
    take('${t.substring(0, point0.start)} ${point0[1]}', 'version removed');
  }
  // A dashed name: the parts that aren't noise, and of those the one the
  // folder names.
  final parts = t.split(RegExp(r'\s+[-–—|]\s+'));
  if (parts.length > 1) {
    final kept = parts.where((s) => !_noiseSegment(s)).toList();
    final named = kept.where((s) => folder.isNotEmpty && (folder.contains(_squash(s)) || _squash(s).contains(folder))).toList();
    final pick = named.length == 1 ? named : kept;
    if (pick.isNotEmpty && pick.length < parts.length) {
      final dropped = parts.where((s) => !pick.contains(s)).map((s) => '"${s.trim()}"').join(', ');
      take(pick.join(' - '), 'removed $dropped');
    }
  }

  // Any other version with a "v" or a dot, after the dashed parts so a
  // "Day 4.5" part goes as a whole.
  final loose = RegExp(r'[\s._-]+(v\.?\d[\w.]*|\d+\.\d[\w.]*)(\s+(alpha|beta|rc\d*|final|demo))?$', caseSensitive: false)
      .firstMatch(t);
  if (loose != null && !(point0 != null && folder.endsWith(point0[1]!))) {
    take(t.substring(0, loose.start), 'version removed');
  }

  // "by Someone" at the end, when the folder doesn't carry that name.
  final by = RegExp(r'\s+by\s+([A-Z][\w.]*(?:\s+[A-Z][\w.]*){0,2})$').firstMatch(t);
  if (by != null && !folder.contains(_squash(by[1]!))) take(t.substring(0, by.start), 'removed "by ${by[1]}"');

  // A season at the end, unless "Season" starts the name.
  final season = RegExp(r'\s+season\s*' '$_numberWord' r'\b.*$', caseSensitive: false).firstMatch(t);
  if (season != null && season.start > 0) take(t.substring(0, season.start), 'removed "${season[0]!.trim()}"');

  // A name written as one word: split it ("SurvivingMyFamilyCh2Pt1").
  if (!t.contains(' ') && t.length >= 8 && !looksAbbreviated(t) && RegExp(r'[a-z]{2}[A-Z]').hasMatch(t) && !RegExp(r'^[a-z][A-Z]').hasMatch(t)) {
    take(camelSplit(t), 'words split');
  }

  // A chapter, part or episode at the end ("Ch2Pt1", "Chapter 2").
  final chapter = RegExp(r'(\s*(?<![a-z])(ch|chapter|pt|part|ep|episode)\.?\s*\d+[a-z]?)+$', caseSensitive: false).firstMatch(t);
  if (chapter != null && chapter.start > 0) take(t.substring(0, chapter.start), 'removed "${chapter[0]!.trim()}"');

  return (title: t, changes: changes);
}
