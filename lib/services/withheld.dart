import '../models/feed_item.dart';
import 'fetch_merge.dart' show tagKey;

/// Tags for games that sexualize minors. The app doesn't list these games in
/// the Feed or its searches, and doesn't download them.
const _withheldTags = {'loli', 'lolis', 'lolicon', 'shota', 'shotas', 'shotacon'};

/// Whether [tags] put a game among the ones the app leaves out.
bool isWithheld(Iterable<String> tags) => tags.any((t) => _withheldTags.contains(tagKey(t)));

/// [items] without the games left out. [shared] is the same list with every
/// site's tags for the same game, in the same order, so a site that doesn't
/// use the tag doesn't let the game through. Azkosel's Corner's feed has no
/// tags of its own: its games wait until their thread has been read.
List<RawFeedItem> withoutWithheld(List<RawFeedItem> items, List<RawFeedItem> shared) => [
      for (var i = 0; i < items.length; i++)
        if (!isWithheld(shared[i].tags) && !(items[i].source == 'azc' && shared[i].tags.isEmpty)) items[i],
    ];
