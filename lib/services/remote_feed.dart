import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/feed_item.dart';
import '../providers/feed_view_provider.dart' show FeedRow;

/// A release's id on the phone. Made from the Feed's own id, which holds the
/// thread's address: the phone gets no links.
String remoteFeedId(RawFeedItem item) => 'feed:${sha1.convert(utf8.encode(item.id)).toString().substring(0, 16)}';

/// Whether [id] is a release's (see [remoteFeedId]) and not a library game's.
bool isRemoteFeedId(String id) => id.startsWith('feed:');

const _kinds = {
  FeedKind.newGame: 'New game',
  FeedKind.update: 'Update',
  FeedKind.complete: 'Complete',
};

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
}) =>
    [
      for (final r in rows)
        () {
          final item = r.item, id = remoteFeedId(r.item);
          return {
            'id': id,
            'title': r.game?.effectiveTitle ?? item.title,
            'dev': item.developer,
            'version': r.version,
            'site': item.source,
            'site_name': siteName(item.source),
            'date': ?item.publishedAt?.toUtc().millisecondsSinceEpoch,
            'kind': item.kind.name,
            'kind_label': _kinds[item.kind]!,
            'tags': item.tags,
            'in_library': r.inLibrary,
            'game_id': ?r.game?.baseKey,
            'newer': r.newer,
            'watching': r.watching,
            'fresh': r.fresh,
            'art': '${artTries[id] ?? 0}.${item.coverUrl.hashCode.toRadixString(36)}',
          };
        }(),
    ];
