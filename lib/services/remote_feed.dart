import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/feed_item.dart';
import '../providers/feed_view_provider.dart' show FeedFilter, FeedRow, FeedShelf;
import 'fetch_merge.dart' show tagKey;

/// A release's id on the phone. Made from the Feed's own id, which holds the
/// thread's address: the phone gets no links.
String remoteFeedId(RawFeedItem item) => 'feed:${sha1.convert(utf8.encode(item.id)).toString().substring(0, 16)}';

/// Whether [id] is a release's (see [remoteFeedId]) and not a library game's.
bool isRemoteFeedId(String id) => id.startsWith('feed:');

const _kinds = {FeedKind.newGame: 'New game', FeedKind.update: 'Update', FeedKind.complete: 'Complete'};

/// The phone launcher's Feed (#82): what remote play's host passes to a
/// paired phone. Titles, versions and tags only, no links and no file paths.
/// The phone asks for a cover by the release's id, as it does for games.
///
/// [artTries] goes into a release's `art` stamp, so a cover that couldn't be
/// had is asked for again with the next list.
List<Map<String, dynamic>> remoteFeed(
  List<FeedRow> rows, {
  required String Function(String site) siteName,
  Map<String, int> artTries = const {},
}) {
  return [
    for (final r in rows)
      () {
        final item = r.item, id = remoteFeedId(r.item);
        return {
          'id': id,
          'title': r.game?.effectiveTitle ?? item.title,
          'dev': item.developer,
          'version': r.version,
          'site': item.source,
          'site_name': r.sites.map(siteName).join(', '),
          'date': ?item.publishedAt?.toUtc().millisecondsSinceEpoch,
          'kind': item.kind.name,
          'kind_label': _kinds[item.kind]!,
          'tags': item.tags,
          'in_library': r.inLibrary,
          'game_id': ?r.game?.baseKey,
          'newer': r.newer,
          'possible': r.possible,
          'watching': r.watching,
          'fresh': r.fresh,
          'art': '${artTries[id] ?? 0}.${item.coverUrl.hashCode.toRadixString(36)}',
        };
      }(),
  ];
}

/// The Feed's filters as the phone shows them: it mirrors the PC's.
Map<String, dynamic> remoteFeedFilter(FeedFilter f) => {
  'shelf': f.shelf.name,
  'query': f.query,
  'hidden_sites': [...f.hiddenSites],
  'wanted': [...f.wanted],
  'unwanted': [...f.unwanted],
  'any': f.anyWanted,
};

/// [f] with what a phone changed. What isn't in [change], or isn't of the
/// right kind, stays as it is.
FeedFilter changeFeedFilter(FeedFilter f, Map<String, dynamic> change) {
  Set<String>? strings(String key) => switch (change[key]) {
    final List l => {for (final v in l.whereType<String>()) v},
    _ => null,
  };
  Set<String>? tags(String key) => strings(key)?.map(tagKey).where((t) => t.isNotEmpty).toSet();
  final shelf = change['shelf'], query = change['query'], any = change['any'];
  return f.copyWith(
    shelf: FeedShelf.values.where((s) => s.name == shelf).firstOrNull,
    query: query is String ? query : null,
    hiddenSites: strings('hidden_sites'),
    wanted: tags('wanted'),
    unwanted: tags('unwanted'),
    anyWanted: any is bool ? any : null,
  );
}

/// An older release from the history, as a row under a search.
Map<String, dynamic> remoteEarlier(FeedRow r, {required String sites}) => {
  'id': remoteFeedId(r.item),
  'title': r.game?.effectiveTitle ?? r.item.title,
  'dev': r.item.developer,
  'version': r.version,
  'date': ?r.item.publishedAt?.toUtc().millisecondsSinceEpoch,
  'sites': sites,
  'game_id': ?r.game?.baseKey,
};
