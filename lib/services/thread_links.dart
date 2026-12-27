// Which forum threads are a library game's, as you've said: the saved link of
// each site, and the threads you said are another game. A creator can close a
// game's thread and open a new one, so the title and the developer can't
// settle it; the app asks (see possibleUpdatesProvider).
import 'dart:io';

import '../models/game_group.dart';
import '../models/user_data.dart';
import '../utils/formatters.dart';
import 'game_layers.dart';
import 'redirect_guard.dart';
import 'update_check_service.dart';

/// Where each site's thread link is kept in a game's data.
const threadLinkKeys = {'f95zone': 'f95_url', 'lewdcorner': 'lc_url', 'azc': 'azc_url'};

/// The game's saved link on [site], or empty.
String savedThreadLink(GameGroup g, String site) => switch (site) {
      'f95zone' => g.newestMeta((v) => v.metaF95Url),
      'lewdcorner' => g.newestMeta((v) => v.metaLcUrl),
      'azc' => g.newestMeta((v) => v.metaAzcUrl),
      _ => '',
    };

/// The threads ("site:threadId") you said aren't [g]. One saved as its link
/// since, by Fetch Metadata or by hand, counts as the game again.
Set<String> rejectedThreadsOf(UserData ud, GameGroup g) {
  final said = ud.rejectedThreads[g.baseKey];
  if (said == null || said.isEmpty) return const {};
  return said.difference({
    for (final site in threadLinkKeys.keys) ?threadVersionKey(savedThreadLink(g, site)),
  });
}

/// Saves [url] as the game in [game]'s thread on its site. The other sites'
/// links stay as they are. It goes where the current link is kept, or with
/// what online fetches found, so a thread picked later in Fetch Metadata
/// still replaces it. Returns false for anything but a forum thread.
bool saveThreadLink(Directory game, String url, {LayerView? view}) {
  final link = forumUrl(url);
  final key = threadLinkKeys[forumSite(link)];
  if (key == null || !isForumUrl(link) || UpdateCheckService.threadId(link) == null) return false;
  final v = view ?? LayerView.current;
  final layer = v.order.firstWhere(
    (l) => '${loadLayer(game, l)[key] ?? ''}'.trim().isNotEmpty,
    orElse: () => layerOnline,
  );
  saveLayer(game, layer, {...loadLayer(game, layer), key: link}, view: v);
  return true;
}

/// What the app asks about a possible update [p] for [g], on the PC and on
/// the phone.
String threadQuestion(GameGroup g, AvailableUpdate p) {
  final where = savedThreadLink(g, p.source).isEmpty
      ? "in a thread with this game's title"
      : 'in a different thread from the one saved for this game';
  return '${fmtVersion(p.version)} is on ${p.sourceLabel}, $where. Is this your game?';
}
