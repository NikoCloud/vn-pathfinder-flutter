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
  id: '2.0.0-beta.4',
  version: 'beta.4',
  headline: 'Remote play is here',
  pitch: 'Play your games on your phone while they run on this PC. The phone opens a page in its '
      'browser, with nothing to install, and your games and saves never leave the PC.',
  actionLabel: 'Set up remote play',
  action: WhatsNewAction.remotePlaySettings,
  items: [
    WhatsNewItem(Icons.auto_awesome_outlined, 'Home picks games by your taste',
        "New on the Feed and Ready to play are ordered by how well a game's tags match your library. "
            'Star the tags you like most; Stats → Tag scores shows why each game ranks where it does.'),
    WhatsNewItem(Icons.bookmark_outline, 'Your progress',
        "Ren'Py games' pages show where your latest save is, your furthest save, and how much of "
            'the game you have read.'),
    WhatsNewItem(Icons.photo_library_outlined, 'Your screenshots',
        'Screenshots you take while playing show on the game page and in Stats → Screenshots. '
            "Use one as the game's card image in a click."),
    WhatsNewItem(Icons.add_link, 'Add link in Archive',
        'Paste a download link, a file host page or a game page, and the app gets the game from it.'),
    WhatsNewItem(Icons.keyboard_outlined, 'Keyboard navigation',
        'Tab and the arrow keys move around everywhere, Enter chooses, and the Menu key opens '
            'right-click menus.'),
    WhatsNewItem(Icons.layers_outlined, 'Choose what your library shows',
        "Your own edits, what an online fetch found and what a game's files say are kept apart. "
            "The View in the Library's ⋯ menu turns each on or off and sets which one wins."),
    WhatsNewItem(Icons.view_agenda_outlined, 'Games in chapters',
        'A game that ships each chapter as its own game can be split into one card per chapter.'),
    WhatsNewItem(Icons.download_done_outlined, 'Downloads that work',
        'File hosts like Datanodes, Viking File and MegaUp work now: their ads open in hidden '
            'tabs. Archives with a password ask you for it.'),
  ],
);
