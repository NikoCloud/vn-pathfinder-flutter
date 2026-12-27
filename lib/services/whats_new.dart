import 'package:flutter/material.dart';

/// The What's new screen: shown once after an update (after the tour on a
/// first run), and from Settings → About any time. One per version that has
/// something to show; versions without one keep the last.
class WhatsNew {
  /// Stored once shown, so it shows once. Changing it shows the screen again.
  final String id;

  /// The version as people read it.
  final String version;

  /// The big headline feature.
  final String headline;
  final String pitch;

  /// A picture for the headline, from assets. Null draws the built-in art.
  final String? image;

  /// The button under the headline, if it has a place to go.
  final String? actionLabel;
  final WhatsNewAction? action;

  final List<WhatsNewItem> items;

  const WhatsNew({
    required this.id,
    required this.version,
    required this.headline,
    required this.pitch,
    this.image,
    this.actionLabel,
    this.action,
    this.items = const [],
  });
}

/// Where a What's new button goes.
enum WhatsNewAction { remotePlaySettings }

class WhatsNewItem {
  final IconData icon;
  final String title;
  final String body;
  const WhatsNewItem(this.icon, this.title, this.body);
}

/// The current version's screen.
const currentWhatsNew = WhatsNew(
  id: '2.0.0-beta.4.2.1',
  version: 'beta.4.2.1',
  headline: 'The Feed on your phone',
  pitch: 'Remote play now has the Feed too: browse new releases, search online and download from '
      'your phone. The game lands in the library on this PC, ready to play.',
  actionLabel: 'Set up remote play',
  action: WhatsNewAction.remotePlaySettings,
  items: [
    WhatsNewItem(Icons.help_outline, 'Is this your game?',
        "When a newer version turns up in another thread with your game's title, the game's page "
            'asks. Say yes and the app follows that thread.'),
    WhatsNewItem(Icons.download_outlined, 'Download from the phone',
        "Pick the site and host, and the host's page opens on this PC and shows on the phone, so "
            'you can get through its waits and checks there.'),
    WhatsNewItem(Icons.article_outlined, 'Full game pages',
        "Swipe a game's card up on the phone for its screenshots, what's new, tags and links."),
    WhatsNewItem(Icons.menu_open_outlined, 'A menu that stays out of the way',
        'Over a game, the phone menu tucks into a small handle. Tap it or pull it down to open '
            'it, or hold it to move it to a corner.'),
    WhatsNewItem(Icons.travel_explore_outlined, 'Search that finds more',
        "The Feed's search covers your library and older releases too. Search online sources "
            'asks the sites, only when you press it.'),
    WhatsNewItem(Icons.history_outlined, 'Earlier releases',
        "Releases older than ten days stay listed below the Feed's cards, by month."),
    WhatsNewItem(Icons.sell_outlined, 'Easier tag filters',
        "Type to find a tag. Tags on the Feed now come from the sites themselves, under the right names."),
    WhatsNewItem(Icons.healing_outlined, 'Fewer crashes',
        'Fixed crashes after the PC slept and when closing the app.'),
  ],
);
