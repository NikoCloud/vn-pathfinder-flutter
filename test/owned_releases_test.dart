// Releases you have under another name: a site's "0.7 Final" for a game that
// calls itself 0.7. Invented games throughout.
import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/models/game_group.dart';
import 'package:vn_pathfinder/models/game_status.dart';
import 'package:vn_pathfinder/models/game_version.dart';
import 'package:vn_pathfinder/models/user_data.dart';
import 'package:vn_pathfinder/providers/feed_view_provider.dart';
import 'package:vn_pathfinder/providers/library_provider.dart';
import 'package:vn_pathfinder/services/release_history.dart';
import 'package:vn_pathfinder/services/update_check_service.dart';

const _thread = 'https://f95zone.to/threads/lantern-bay.111/';

GameGroup _game(String version, {String? folder}) => GameGroup(baseKey: 'lanternbay', displayName: 'Lantern Bay', versions: [
      GameVersion(
        folderName: folder ?? 'LanternBay-$version',
        folderPath: Directory(folder ?? 'LanternBay-$version'),
        baseKey: 'lanternbay',
        versionStr: version,
        displayName: 'Lantern Bay',
        localSaveDir: Directory('saves'),
        metadata: const {'f95_url': _thread},
      ),
    ]);

/// The update the app shows for [g] when F95Zone has [site].
String? _update(GameGroup g, String site, UserData ud) => UpdateCheckService.findUpdates(
      groups: [g],
      f95Versions: {111: site},
      titleLinks: const {},
      confirmedTitleLink: (_) => null,
      history: ReleaseHistory(),
      youHave: (g) => releasesYouHave(g, ud),
    ).confirmed['lanternbay']?.version;

class _UserData extends UserDataNotifier {
  _UserData(super.ref) : super(initial: const UserData());
  @override
  Future<void> save() async {}
}

void main() {
  test('what a release you have covers', () {
    for (final (have, site, covered) in [
      ('0.7 Final', 'v0.7 Final', true),
      ('0.7 Final', '0.7-final', true),
      ('0.7 Final', '0.7 Final PC', true),
      ('0.7 Final', '0.7', true),
      ('0.7 Final', '0.6', true),
      ('0.7 Final', 'Final', true),
      ('0.7 Final', '0.7 Final Bugfix', false),
      ('0.7 Final', '0.7.1', false),
      ('0.7 Final', '0.8', false),
      ('0.7', 'Final', false),
      ('Completed', '0.8', false),
      ('Chapter 3', 'Chapter 3', true),
      ('Chapter 3', 'Chapter 4', false),
      ('Chapter 3', '0.3', false),
    ]) {
      expect(coversRelease(have, site), covered, reason: 'have $have, site $site');
    }
  });

  test('"I already have this" stops the reminder until something newer is out, and undoes', () {
    final container = ProviderContainer(overrides: [userDataProvider.overrideWith((ref) => _UserData(ref))]);
    addTearDown(container.dispose);
    final g = _game('0.7');
    UserData ud() => container.read(userDataProvider);
    expect(_update(g, '0.7 Final', ud()), '0.7 Final');

    container.read(userDataProvider.notifier).markReleaseOwned(g, '0.7 Final');
    expect(_update(g, '0.7 Final', ud()), isNull);
    expect(_update(g, '0.8', ud()), '0.8');

    final saved = UserData.fromJson(jsonDecode(jsonEncode(ud().toJson())) as Map<String, dynamic>);
    expect(_update(g, '0.7 Final', saved), isNull, reason: 'kept after a restart');
    expect(_update(_game('0.5'), '0.7 Final', saved), '0.7 Final', reason: 'you went back to an older version');

    container.read(userDataProvider.notifier).forgetReleaseNames(g);
    expect(_update(g, '0.7 Final', ud()), '0.7 Final');
  });

  test('a download is remembered by its folder, and a later one there replaces it', () {
    final container = ProviderContainer(overrides: [userDataProvider.overrideWith((ref) => _UserData(ref))]);
    addTearDown(container.dispose);
    final notifier = container.read(userDataProvider.notifier);
    UserData ud() => container.read(userDataProvider);
    final g = _game('0.7', folder: 'Lantern Bay');
    notifier.setDownloadedAs('Lantern Bay', '0.7 Final');
    expect(_update(g, '0.7 Final', ud()), isNull);
    expect(_update(g, '0.7 Final Bugfix', ud()), '0.7 Final Bugfix');
    expect(_update(_game('0.7', folder: 'Another'), '0.7 Final', ud()), '0.7 Final');
    notifier.setDownloadedAs('Lantern Bay', '');
    expect(_update(g, '0.7 Final', ud()), '0.7 Final');
  });

  test('the Feed stops calling it an update too', () {
    final g = _game('0.7');
    final item = RawFeedItem(
        id: 'f95zone::1', source: 'f95zone', sourceLabel: 'F95Zone', title: 'Lantern Bay', rawBody: 'Version: 0.7 Final', url: _thread);
    bool newer(List<String> have) => buildFeedRows(
          items: [item],
          matcher: FeedMatcher([g], const {}),
          hiddenSites: const {},
          watching: const {},
          muted: const {},
          seenAt: null,
          youHave: (_) => have,
        ).single.newer;
    expect(newer(const []), isTrue);
    expect(newer(const ['0.7 Final']), isFalse);
  });

  test('merging two games keeps what you said about both', () {
    const ud = UserData(ownedReleases: {'a': {'0.7 Final': '0.7'}, 'b': {'0.6 VIP': '0.6'}});
    expect(ud.withGameMerged('a', 'b').ownedReleases, {'b': {'0.7 Final': '0.7', '0.6 VIP': '0.6'}});
  });
}
