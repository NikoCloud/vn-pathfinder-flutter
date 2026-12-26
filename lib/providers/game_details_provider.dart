import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/feed_item.dart';
import '../models/game_group.dart';
import '../models/game_status.dart';
import '../models/version_path.dart' show sameVersion;
import '../services/fetch_merge.dart' show mergeTags;
import '../services/redirect_guard.dart';
import '../services/thread_parser.dart';
import '../utils/formatters.dart';
import 'feed_view_provider.dart';
import 'thread_provider.dart';
import 'update_provider.dart';

/// `ref.read`, from a widget or a provider.
typedef Reader = T Function<T>(ProviderListenable<T> provider);

/// A thread a game can be got from, on one site.
typedef ThreadSource = ({String source, String url});

/// The threads for a game: where the Feed saw it first, then saved links, then
/// any other site the Feed has it on.
List<ThreadSource> threadSourcesFrom(RawFeedItem? item, GameGroup? group, Reader read) {
  final out = <ThreadSource>[];
  void add(String source, String url) {
    // Only forum threads: these open in the signed-in browser. Azkosel's
    // Corner's RSS links arrive over http; the sheet stores and opens https.
    url = forumUrl(url);
    if (url.isNotEmpty && isForumUrl(url) && !out.any((s) => s.source == source)) out.add((source: source, url: url));
  }

  if (item != null) add(item.source, item.url);
  if (group != null) {
    add('f95zone', group.newestMeta((v) => v.metaF95Url));
    // A thread found by title only when it's clearly this game (#46).
    final f95Id = matchedTitleLink(read(updateCheckProvider), group);
    if (f95Id != null) add('f95zone', 'https://f95zone.to/threads/$f95Id/');
    add('lewdcorner', group.newestMeta((v) => v.metaLcUrl));
    add('azc', group.newestMeta((v) => v.metaAzcUrl));
  }
  final title = item?.title ?? group?.effectiveTitle;
  if (title != null) {
    for (final other in read(feedForGameProvider(feedTitleKey(title)))) {
      add(other.source, other.url);
    }
  }
  return out;
}

/// What a game's page says about it, on the PC and on the phone (#82): from
/// your copy, its thread and the Feed, in that order.
class GameDetails {
  final String developer;
  final String synopsis;
  final List<String> tags;

  /// Pictures: files of your copy, else the thread's addresses.
  final List<String> shots;
  final List<ThreadChange> changes;
  final List<String> installed;
  final String latest;

  /// The thread's rating out of 5; 0 when none.
  final double rating;
  final List<SupportLink> supportLinks;
  final List<OtherGameLink> otherGames;

  /// How [changes] spells [latest], or empty when it isn't there.
  String get changesFor => changes.where((c) => sameVersion(c.version, latest)).firstOrNull?.version ?? '';

  const GameDetails({
    required this.developer,
    required this.synopsis,
    required this.tags,
    required this.shots,
    required this.changes,
    required this.installed,
    required this.latest,
    required this.rating,
    required this.supportLinks,
    required this.otherGames,
  });
}

/// [related] is the Feed's rows for the same game, [update] the version of a
/// known update, and [art] your copy's pictures, the cover first.
GameDetails gameDetails({
  GameGroup? group,
  RawFeedItem? item,
  List<RawFeedItem> related = const [],
  ThreadInfo? thread,
  String? update,
  List<File> art = const [],
}) {
  final g = group;
  final details = thread?.details;
  final developer = [g?.effectiveDeveloper ?? '', item?.developer ?? '', details?.developer ?? '']
      .firstWhere((d) => d.isNotEmpty, orElse: () => '');
  final synopsis = [g?.newestMeta((v) => v.metaSynopsis) ?? '', details?.synopsis ?? '', item?.overview ?? '']
      .firstWhere((s) => s.isNotEmpty, orElse: () => '');
  // Every site's tags for the game, once each: the thread's, the Feed's,
  // then the ones Fetch Metadata saved (which can include VNDB's).
  final fetchedTags = [
    for (final t in mergeTags([
      ('thread', details?.tags ?? const []),
      if (item != null) ('feed', withSharedTags([item], related).single.tags),
      ('saved', g?.newestMetaTags ?? const []),
    ]))
      t.tag,
  ];
  final shots = art.length > 1
      ? art.skip(1).map((f) => f.path).toList()
      : details?.screenshotUrls ?? const <String>[];

  final changes = thread?.downloads.changes ?? const <ThreadChange>[];
  final installed = g?.versions.map((v) => v.versionStr).where((v) => v.isNotEmpty).toList() ?? const <String>[];
  final fromSite = (item != null ? extractFeedVersion(item) : null) ??
      (details != null && details.version.isNotEmpty ? details.version : null) ??
      changes.firstOrNull?.version;
  // For a game you have, a site's version is the latest only when it's
  // clearly newer than the installed one: the forum may spell the same
  // version differently ("Chapter 3.6.5 Patched" for "3.6.5") (#46).
  final latest = update ??
      (installed.isEmpty
          ? (fromSite ?? '')
          : (fromSite != null && isClearlyNewer(fromSite, installed.last) ? fromSite : installed.last));
  return GameDetails(
    developer: developer,
    synopsis: synopsis,
    tags: fetchedTags,
    shots: shots,
    changes: changes,
    installed: installed,
    latest: latest,
    rating: details?.rating ?? 0,
    supportLinks: supportLinksFromUrls([
      ...?details?.supportLinks,
      if (g != null) ...g.newestMetaSupportLinks,
    ]),
    otherGames: otherGameLinksFrom(
      [
        ...?details?.otherGames,
        if (g != null) ...g.newestMetaOtherGames,
      ],
      excludeTitle: g?.effectiveTitle ?? item?.title ?? '',
    ),
  );
}
