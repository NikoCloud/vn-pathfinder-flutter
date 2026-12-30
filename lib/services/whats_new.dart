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

  /// Drawn large beside the headline instead of the built-in art.
  final IconData? icon;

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
    this.icon,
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
  headline: 'Downloads that finish',
  pitch: 'Start a download, close the page and carry on. Mega downloads now finish and unpack like any '
      'other, and the ads a file host opens close once your file starts.',
  icon: Icons.download_done_rounded,
  items: [
    WhatsNewItem(Icons.style_outlined, 'One card per game',
        'The Feed shows each game once, with its newest version, the site that had it first, and the '
            'others that have it.'),
    WhatsNewItem(Icons.help_outline, 'Is this your game?',
        "When a newer version turns up in another thread with your game's title, the game's page "
            'asks. Say yes and the app follows that thread.'),
    WhatsNewItem(Icons.history_outlined, 'Earlier releases follow your filters',
        'Turn a site off or open a shelf, and the list of older releases shows only what matches.'),
    WhatsNewItem(Icons.forum_outlined, 'Join the Discord',
        'Settings, About now links to the Discord, for questions and ideas, and to a place to report '
            'a problem.'),
    WhatsNewItem(Icons.public_outlined, 'A new built-in browser engine',
        'The same code the Linux and Mac versions will use. Your sign-ins carry over.'),
    WhatsNewItem(Icons.sell_outlined, 'Fairer tag scores',
        'A game you only watch now counts half as much as one in your library.'),
    WhatsNewItem(Icons.smartphone_outlined, 'The Feed on your phone',
        'New in beta.4.2: remote play has the Feed too. Browse, search and download from your phone, and '
            'the game lands in the library on this PC.'),
  ],
);
