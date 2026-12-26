import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/feed_item.dart';
import '../providers/feed_view_provider.dart' show FeedRow;
import 'feed_service.dart';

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
///
/// A row stands for a release on every site that has it. [items] are the
/// Feed's own, one per site: a row's `others` are the other sites' copies,
/// so with its site turned off on the phone the next one stands in, as on
/// the PC.
List<Map<String, dynamic>> remoteFeed(
  List<FeedRow> rows, {
  required String Function(String site) siteName,
  List<RawFeedItem> items = const [],
  Map<String, int> artTries = const {},
}) {
  final byRelease = <String, List<RawFeedItem>>{};
  for (final i in items) {
    final key = FeedService.releaseKey(i);
    if (key.isNotEmpty) byRelease.putIfAbsent(key, () => []).add(i);
  }
  int? ms(DateTime? at) => at?.toUtc().millisecondsSinceEpoch;
  return [
    for (final r in rows)
      () {
        final item = r.item, id = remoteFeedId(r.item);
        final others = <String, RawFeedItem>{};
        for (final o in byRelease[FeedService.releaseKey(item)] ?? const <RawFeedItem>[]) {
          if (o.source != item.source) others.putIfAbsent(o.source, () => o);
        }
        return {
          'id': id,
          'title': r.game?.effectiveTitle ?? item.title,
          'dev': item.developer,
          'version': r.version,
          'site': item.source,
          'site_name': siteName(item.source),
          'date': ?ms(item.publishedAt),
          if (others.isNotEmpty)
            'others': [
              // The earliest first: it's the one that stands in.
                for (final o in others.values.toList()
                  ..sort((a, b) => (a.publishedAt ?? DateTime(9999)).compareTo(b.publishedAt ?? DateTime(9999))))
                {
                  'site': o.source,
                  'site_name': siteName(o.source),
                  'date': ?ms(o.publishedAt),
                  'kind': o.kind.name,
                  'kind_label': _kinds[o.kind]!,
                },
            ],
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
}
