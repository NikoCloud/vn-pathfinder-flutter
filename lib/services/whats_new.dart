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
  id: '2.0.0-beta.4.1.2',
  version: 'beta.4.1.2',
  headline: 'Your library on your phone',
  pitch: 'Remote play now opens to your library: covers, what you were playing, search and '
      'filters. Tap Play and the game starts on this PC and comes up on the phone.',
  actionLabel: 'Set up remote play',
  action: WhatsNewAction.remotePlaySettings,
  items: [
    WhatsNewItem(Icons.auto_fix_high_outlined, 'Fill in from game files',
        "In the Library's ⋯ menu: reads every Ren'Py game's own files for its name, version and "
            'cover, in the background. It never overwrites your own edits, and every change can be undone.'),
    WhatsNewItem(Icons.swap_horiz, 'Library and back',
        'In a game, the Library tab at the top opens your library. While the game runs, the '
            'Game tab in the same spot takes you straight back.'),
    WhatsNewItem(Icons.touch_app_outlined, 'A trackpad',
        "Turn it on from the phone's ⋯ drawer for small buttons and mini games. Taps on the "
            'picture still click where you touch.'),
    WhatsNewItem(Icons.zoom_in, 'Pinch to zoom',
        "Zoom into the game with two fingers. While zoomed, the view follows the trackpad's cursor."),
    WhatsNewItem(Icons.install_mobile_outlined, 'Install it on the phone',
        "Over Tailscale's secure link the page installs as an app, with its own icon, full screen."),
    WhatsNewItem(Icons.sports_esports_outlined, 'Controllers',
        'A controller paired with the phone moves around the library and starts games.'),
    WhatsNewItem(Icons.explore_outlined, 'A new icon',
        'VN Pathfinder has its own compass icon, on the PC and on the phone.'),
  ],
);
