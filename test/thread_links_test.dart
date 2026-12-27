// "Is this your game?": saving the thread you follow, remembering the ones
// you turned down, and what the Feed and the phone then say. Invented games
// and threads throughout.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/models/game_group.dart';
import 'package:vn_pathfinder/models/game_version.dart';
import 'package:vn_pathfinder/models/user_data.dart';
import 'package:vn_pathfinder/providers/feed_view_provider.dart';
import 'package:vn_pathfinder/providers/game_details_provider.dart';
import 'package:vn_pathfinder/providers/library_provider.dart';
import 'package:vn_pathfinder/providers/thread_provider.dart';
import 'package:vn_pathfinder/providers/update_provider.dart';
import 'package:vn_pathfinder/services/game_layers.dart';
import 'package:vn_pathfinder/services/remote_page.dart';
import 'package:vn_pathfinder/services/thread_links.dart';
import 'package:vn_pathfinder/services/update_check_service.dart';
import 'package:vn_pathfinder/widgets/game/game_page.dart';

const _old = 'https://azkoselscorner.com/index.php?threads/lantern-bay.333/';
const _new = 'http://azkoselscorner.com/index.php?threads/lantern-bay-2.823/';
const _newHttps = 'https://azkoselscorner.com/index.php?threads/lantern-bay-2.823/';
const _possible = AvailableUpdate(version: '2.2', source: 'azc', url: _new, sites: {'azc': _new}, confirmed: false);

GameGroup _game({Map<String, dynamic> links = const {'azc_url': _old}, Directory? folder}) => GameGroup(
      baseKey: 'lanternbay',
      displayName: 'Lantern Bay',
      versions: [
        GameVersion(
          folderName: 'LanternBay-2.1.4',
          folderPath: folder ?? Directory('LanternBay-2.1.4'),
          baseKey: 'lanternbay',
          versionStr: '2.1.4',
          displayName: 'Lantern Bay',
          localSaveDir: Directory('saves'),
          metadata: links,
        ),
      ],
    );

RawFeedItem _item(String url) =>
    RawFeedItem(id: 'azc::$url', source: 'azc', sourceLabel: 'azc', title: 'Lantern Bay', rawBody: 'Version: 2.2', url: url);

List<FeedRow> _rows(GameGroup g, {UserData ud = const UserData(), Map<String, AvailableUpdate> possible = const {}}) => buildFeedRows(
      items: [_item(_new)],
      matcher: FeedMatcher([g], const {}, rejected: (g) => rejectedThreadsOf(ud, g)),
      hiddenSites: const {},
      watching: const {},
      muted: const {},
      seenAt: null,
      possible: possible,
    );

class _Library extends LibraryNotifier {
  _Library(super.ref, GameGroup g) {
    state = LibraryState(groups: [g]);
  }
  int scans = 0;
  @override
  Future<void> scan() async => scans++;
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('vnp_threads'));
  tearDown(() => dir.deleteSync(recursive: true));
  Map<String, dynamic> shown() => jsonDecode(File(p.join(dir.path, '.vnpf', 'metadata.json')).readAsStringSync()) as Map<String, dynamic>;

  group('saving the link', () {
    test('replaces that site only, as https, and a later fetch still wins', () {
      saveLayer(dir, layerOnline, {'title': 'Lantern Bay', 'azc_url': _old, 'lc_url': 'https://lewdcorner.com/threads/a.5/'});
      expect(saveThreadLink(dir, _new), isTrue);
      expect(shown()['azc_url'], _newHttps);
      expect(shown()['lc_url'], 'https://lewdcorner.com/threads/a.5/');
      expect(shown()['title'], 'Lantern Bay');
      saveLayer(dir, layerOnline, {'azc_url': _old});
      expect(shown()['azc_url'], _old);
    });

    test('replaces a link kept with the hand edits', () {
      saveLayer(dir, layerManual, {'azc_url': _old, 'title': 'Mine'});
      expect(saveThreadLink(dir, _new), isTrue);
      expect(shown()['azc_url'], _newHttps);
      expect(shown()['title'], 'Mine');
    });

    test('takes forum threads only', () {
      expect(saveThreadLink(dir, 'https://example.test/threads/x.1/'), isFalse);
      expect(saveThreadLink(dir, 'https://f95zone.to/members/x.1/'), isFalse);
      expect(Directory(p.join(dir.path, '.vnpf')).existsSync(), isFalse);
    });
  });

  test('a rejected thread is kept, moves with a merge, and ends when saved as the link', () {
    const ud = UserData(rejectedThreads: {'lanternbay': {'azc:823'}});
    final back = UserData.fromJson(jsonDecode(jsonEncode(ud.toJson())) as Map<String, dynamic>);
    expect(rejectedThreadsOf(back, _game()), {'azc:823'});
    expect(rejectedThreadsOf(back, _game(links: {'azc_url': _newHttps})), isEmpty);
    expect(back.withGameMerged('lanternbay', 'other').rejectedThreads, {'other': {'azc:823'}});
  });

  test('the Feed says possible, then nothing once rejected, then new once followed', () {
    final asked = _rows(_game(), possible: {'lanternbay': _possible}).single;
    expect((asked.possible, asked.newer, asked.inLibrary), (true, false, true));
    final rejected = _rows(_game(), ud: const UserData(rejectedThreads: {'lanternbay': {'azc:823'}})).single;
    expect((rejected.possible, rejected.inLibrary), (false, false));
    final followed = _rows(_game(links: {'azc_url': _newHttps})).single;
    expect((followed.possible, followed.newer), (false, true));
  });

  test('the phone gets the question first', () {
    final page = remotePage('g', gameDetails(group: _game()),
        ask: (text: threadQuestion(_game(), _possible), thread: 'azc:823', url: '', error: ''));
    final ask = (page['sections'] as List).first as Map;
    expect((ask['type'], ask['thread'], ask.containsKey('url')), ('ask', 'azc:823', false));
    expect(ask['text'], contains("Azkosel's Corner, in a different thread"));
  });

  Future<(ProviderContainer, _Library)> pump(WidgetTester t, GameGroup g) async {
    await t.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    late _Library library;
    final c = ProviderContainer(overrides: [
      libraryProvider.overrideWith((ref) => library = _Library(ref, g)),
      updateCheckProvider.overrideWith((ref) => UpdateCheckNotifier.seeded(ref)),
      threadProvider.overrideWith((ref, url) async => null),
      feedForGameProvider.overrideWith((ref, key) => const []),
      availableUpdatesProvider.overrideWith((ref) => const {}),
      possibleUpdatesProvider.overrideWith((ref) =>
          ref.watch(userDataProvider).rejectedThreads.isEmpty ? const {'lanternbay': _possible} : const {}),
    ]);
    addTearDown(c.dispose);
    c.read(libraryProvider);
    await t.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(home: Scaffold(body: GameView(group: g))),
    ));
    await t.pump();
    return (c, library);
  }

  testWidgets('Yes on the game page saves the thread and rescans', (t) async {
    final (_, library) = await pump(t, _game(folder: dir));
    await t.tap(find.text('Yes, follow this thread'));
    await t.pump();
    expect(shown()['azc_url'], _newHttps);
    expect(library.scans, 1);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('Not my game puts the question away', (t) async {
    final (c, _) = await pump(t, _game(folder: dir));
    await t.tap(find.text('Not my game'));
    await t.pump();
    expect(c.read(userDataProvider).rejectedThreads, {'lanternbay': {'azc:823'}});
    expect(find.text('Not my game'), findsNothing);
    expect(Directory(p.join(dir.path, '.vnpf')).existsSync(), isFalse);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });
}
