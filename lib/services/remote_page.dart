import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../providers/game_details_provider.dart' show GameDetails;
import '../utils/formatters.dart' show fmtVersion;

/// A picture's id on the phone. The phone never sees where it's kept: the app
/// remembers that by [key]. `shot:` is the small one, `full:` the big one.
String remoteShotKey(String source) => sha1.convert(utf8.encode(source)).toString().substring(0, 16);

/// The key in a picture's id, or null when it isn't one.
String? shotKeyOf(String id) => id.startsWith('shot:') || id.startsWith('full:') ? id.substring(5) : null;

/// A game's page for the phone (#82): the app decides what's on it, in
/// sections, and the phone draws them. No file paths, and picture addresses
/// only as ids; the links are the ones the PC's page shows.
Map<String, dynamic> remotePage(
  String id,
  GameDetails d, {
  bool loading = false,
  ({String text, String thread, String url, String error})? ask,
  String note = '',
  String personal = '',
  List<({String label, String value})> facts = const [],
  List<({String label, String url})> siteLinks = const [],
  List<({String label, String url})> supportLinks = const [],
  List<({String label, String url})> otherGames = const [],
  List<String> yourShots = const [],
}) {
  final notes = [
    for (final c in d.changes)
      if (c.version.isNotEmpty && c.version == d.changesFor) ...c.notes,
  ];
  Map<String, dynamic> links(String title, List<({String label, String url})> l) => {
    'type': 'links',
    'title': title,
    'links': [
      for (final e in l) {'label': e.label, 'url': e.url},
    ],
  };
  List<String> ids(Iterable<String> shots) => [for (final s in shots) 'shot:${remoteShotKey(s)}'];
  return {
    't': 'page',
    'id': id,
    'loading': loading,
    'sections': [
      // A possible update to settle; answered with `thread_answer`.
      if (ask != null)
        {
          'type': 'ask',
          'title': 'Possible update',
          'text': ask.text,
          'thread': ask.thread,
          if (ask.url.isNotEmpty) 'url': ask.url,
          if (ask.error.isNotEmpty) 'error': ask.error,
        },
      if (d.synopsis.isNotEmpty) {'type': 'text', 'title': 'About this game', 'text': d.synopsis},
      if (d.shots.isNotEmpty) {'type': 'shots', 'title': 'Screenshots', 'shots': ids(d.shots)},
      if (notes.isNotEmpty) {'type': 'list', 'title': "What's new in ${fmtVersion(d.latest)}", 'items': notes},
      if (yourShots.isNotEmpty) {'type': 'shots', 'title': 'Your screenshots', 'shots': ids(yourShots)},
      if (facts.isNotEmpty)
        {
          'type': 'facts',
          'title': 'Details',
          'rows': [
            for (final f in facts) {'label': f.label, 'value': f.value},
          ],
        },
      if (d.tags.isNotEmpty) {'type': 'tags', 'title': 'Tags', 'tags': d.tags},
      if (personal.trim().isNotEmpty) {'type': 'text', 'title': 'Your notes', 'text': personal.trim()},
      if (siteLinks.isNotEmpty) links('Links', siteLinks),
      if (supportLinks.isNotEmpty) links('Support the developer', supportLinks),
      if (otherGames.isNotEmpty) links(d.developer.isEmpty ? 'Other games' : 'Other games by ${d.developer}', otherGames),
      if (note.isNotEmpty) {'type': 'note', 'text': note},
    ],
  };
}
