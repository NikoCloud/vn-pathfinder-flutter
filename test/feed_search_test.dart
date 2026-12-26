// The Feed's search (#58): what's on this PC first, then the sites, only when
// asked. And the phone launcher's Feed list (#82). Invented games.
import 'package:vn_pathfinder/models/game_group.dart';
import 'package:vn_pathfinder/models/game_version.dart';
import 'package:vn_pathfinder/services/remote_feed.dart';
import 'package:vn_pathfinder/widgets/common/kit.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/models/user_data.dart';
import 'package:vn_pathfinder/providers/feed_provider.dart';
import 'package:vn_pathfinder/providers/feed_view_provider.dart';
import 'package:vn_pathfinder/providers/library_provider.dart';
import 'package:vn_pathfinder/providers/release_history_provider.dart';
import 'package:vn_pathfinder/providers/settings_provider.dart';
import 'package:vn_pathfinder/providers/shell_provider.dart';
import 'package:vn_pathfinder/providers/update_provider.dart';
import 'package:vn_pathfinder/screens/feed_screen.dart';
import 'package:vn_pathfinder/services/release_history.dart';

class _Library extends LibraryNotifier {
  _Library(super.ref) {
    state = LibraryState(groups: [_game("lantern", "Lantern Bay", "0.4"), _game("orchard", "Orchard of Lanterns", "1.0"), _game("tides", "Quiet Tides", "2.0")]);
  }
  @override
  Future<void> scan() async {}
}

class _UserData extends UserDataNotifier {
  _UserData(super.ref) : super(initial: const UserData(hidden: {'orchard-hidden'}));
  @override
  Future<void> save() async {}
}

class _Settings extends SettingsNotifier {
  _Settings(AppSettings s) {
    state = s;
  }
  @override
  Future<void> save() async {}
}

class _History extends ReleaseHistory {
  @override
  void save() {}
}

RawFeedItem _item(String title, String version, int thread, DateTime at,
        {String site = 'f95zone', List<String> tags = const ['romance'], String extra = ''}) =>
    RawFeedItem(
      id: '$site::$thread',
      source: site,
      sourceLabel: site,
      title: title,
      rawBody: ['Version: $version', if (tags.isNotEmpty) 'Tags: ${tags.join(', ')}', if (extra.isNotEmpty) extra].join('\n'),
      url: 'https://${site == 'f95zone' ? 'f95zone.to' : 'lewdcorner.com'}/threads/game.$thread/',
      publishedAt: at,
      author: 'nobody@example.com (Studio ${thread % 40})',
    );

GameGroup _game(String key, String title, String version) => GameGroup(
      baseKey: key,
      displayName: title,
      versions: [
        GameVersion(
          folderName: '$key-$version',
          folderPath: Directory('$key-$version'),
          baseKey: key,
          versionStr: version,
          displayName: title,
          localSaveDir: Directory('saves'),
        ),
      ],
    );

/// Answers a search without the network.
class _Search extends SiteSearchNotifier {
  _Search(super.ref, this.answer);
  final List<RawFeedItem> answer;
  final asked = <String>[];
  @override
  Future<void> search(String query, Set<String> sites) async {
    asked.add(query);
    state = SiteSearchState(query: query.trim().toLowerCase(), sites: sites, items: answer, done: true);
  }

  @override
  void recall(String query, Set<String> sites) {}
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final (family, file) in [('Inter', 'Inter-'), ('JetBrains Mono', 'JetBrainsMono-'), ('Newsreader', 'Newsreader-Display')]) {
      final loader = FontLoader(family);
      for (final f in Directory('assets/fonts').listSync().whereType<File>()) {
        if (f.uri.pathSegments.last.startsWith(file)) loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
      }
      await loader.load();
    }
  });

  final now = DateTime.now();
  DateTime ago(int days) => now.subtract(Duration(days: days));
  late _Search search;

  ProviderContainer container({bool lockdown = false}) {
    final feed = [_item('Lantern Bay', '0.5', 1, ago(1)), _item('Neon Parallel', '1.0', 2, ago(2))];
    final store = ReleaseHistoryStore(_History())
      ..record([...feed, _item('Lantern Road', '0.2', 3, ago(40)), _item('Lantern Road', '0.3', 3, ago(30)), _item('Glass Harbor', '0.1', 4, ago(50))]);
    return ProviderContainer(overrides: [
      settingsProvider.overrideWith((ref) => _Settings(AppSettings(lockdown: lockdown, feedEnabled: true, tutorialDone: true))),
      libraryProvider.overrideWith((ref) => _Library(ref)),
      userDataProvider.overrideWith((ref) => _UserData(ref)),
      feedProvider.overrideWith((ref) => FeedNotifier.seeded(ref, FeedState(items: feed))),
      updateCheckProvider.overrideWith((ref) => UpdateCheckNotifier.seeded(ref)),
      releaseHistoryProvider.overrideWith((ref) => store),
      siteSearchProvider.overrideWith((ref) => search = _Search(ref, [
            _item('Lantern Road', '0.3', 3, ago(30)),
            _item('Lantern Keepers', '0.9', 9, ago(200)),
          ])),
    ]);
  }

  test('words match in any order', () {
    expect(matchesWords('bay lan', ['Lantern Bay', 'Quillfen']), isTrue);
    expect(matchesWords('quill bay', ['Lantern Bay', 'Quillfen']), isTrue);
    expect(matchesWords('bay road', ['Lantern Bay', 'Quillfen']), isFalse);
    expect(matchesWords('  ', ['Lantern Bay']), isFalse);
  });

  test('a search covers the library and older releases, each shown once', () async {
    final c = container();
    c.read(feedFilterProvider.notifier).state = const FeedFilter(query: 'lantern');
    List<String> mine() => [for (final g in c.read(feedLibraryMatchesProvider)) g.effectiveTitle];
    List<String> older() => [for (final e in c.read(feedEarlierMatchesProvider)) '${e.title} ${e.version}'];
    expect([for (final r in c.read(feedRowsProvider)) r.item.title], ['Lantern Bay']);
    expect(mine(), ['Orchard of Lanterns'], reason: 'Lantern Bay is already there as a release');
    expect(older(), ['Lantern Road 0.3', 'Lantern Road 0.2']);
    expect(c.read(currentSiteSearchRowsProvider), isEmpty, reason: 'nothing is asked by typing');

    c.read(siteSearchProvider);
    await search.search('lantern', c.read(siteSearchSitesProvider));
    expect([for (final r in c.read(currentSiteSearchRowsProvider)) r.item.title], unorderedEquals(['Lantern Road', 'Lantern Keepers']));
    expect(older(), ['Lantern Road 0.2'], reason: '0.3 is among the online results now');

    c.read(feedFilterProvider.notifier).state = const FeedFilter(query: 'glass');
    expect(c.read(currentSiteSearchRowsProvider), isEmpty, reason: 'other words, other answer');
    c.read(feedFilterProvider.notifier).state = const FeedFilter(query: 'lantern', wanted: {'romance'});
    expect(mine(), isEmpty, reason: 'these games have no tags');
    expect(older(), isEmpty, reason: 'the history keeps none');
    c.read(feedFilterProvider.notifier).state = const FeedFilter(query: 'lantern', unwanted: {'romance'});
    expect(mine(), containsAll(['Orchard of Lanterns', 'Lantern Bay']), reason: 'nothing in them to exclude');
    expect(older(), isNotEmpty);
    c.read(feedFilterProvider.notifier).state = const FeedFilter();
    expect(mine(), isEmpty);
    expect(older(), isEmpty);
    c.dispose();
  });

  testWidgets('typing asks nothing; the button and Enter do; offline it says so', (t) async {
    for (final (size, lockdown) in [(const Size(1440, 900), false), (const Size(960, 600), false), (const Size(1440, 900), true)]) {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = container(lockdown: lockdown);
      final shot = GlobalKey();
      await t.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          theme: c.read(appThemeDataProvider),
          home: RepaintBoundary(key: shot, child: const Material(child: FeedScreen())),
        ),
      ));
      await t.pump();
      Future<void> picture(String what) async {
        final dir = Platform.environment['VNPF_SHOTS'];
        if (dir == null) return;
        await t.pump(const Duration(milliseconds: 400));
        await t.runAsync(() async {
          final image = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$dir/search_${size.width.toInt()}${lockdown ? '_offline' : ''}_$what.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      expect(find.text('Search online sources'), findsNothing);
      final box = find.byType(EditableText).first;
      await t.tap(box);
      await t.enterText(box, 'lantern');
      await t.pump();
      await t.pump();
      final button = find.widgetWithText(VpButton, 'Search online sources');
      expect(button.hitTestable(), findsOneWidget, reason: 'in sight without scrolling');
      expect(t.widget<EditableText>(box).focusNode.hasFocus, isTrue, reason: 'typing goes on');
      expect(find.text('1 game'), findsOneWidget);
      expect(search.asked, isEmpty);
      await picture('typed');
      if (lockdown) {
        expect(find.textContaining("You're offline"), findsOneWidget);
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pump();
        expect(search.asked, isEmpty);
      } else {
        if (size.width > 1000) {
          await t.tap(button);
        } else {
          await t.testTextInput.receiveAction(TextInputAction.done);
        }
        await t.pump();
        expect(search.asked, ['lantern']);
        expect(find.text('Found online').hitTestable(), findsOneWidget);
        await picture('found');
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await t.pump(const Duration(seconds: 10));
    }
  });

  test('the search button says the same on the PC and the phone', () {
    final c = container();
    expect(c.read(siteSearchPromptProvider).can, isFalse, reason: 'nothing typed');
    c.read(feedFilterProvider.notifier).state = const FeedFilter(query: 'lantern');
    final before = c.read(siteSearchPromptProvider);
    expect((before.label, before.can, before.busy), ('Search online sources', true, false));
    searchFeedOnline(c.read);
    expect(search.asked, ['lantern']);
    expect(c.read(siteSearchPromptProvider).label, 'Search online again');
    expect(c.read(currentSiteSearchRowsProvider), isNotEmpty);
    final row = c.read(feedEarlierMatchesProvider).firstOrNull;
    if (row != null) expect(earlierItem(row).title, row.title);
  });

  test("a phone's filter change is the PC's, field by field", () {
    const before = FeedFilter(query: 'lantern', hiddenSites: {'azc'}, wanted: {'romance'}, list: true);
    final after = changeFeedFilter(before, {
      'shelf': 'updates',
      'hidden_sites': ['f95zone'],
      'unwanted': ['Slow Burn', '!!'],
      'any': true,
      'wanted': 'not a list',
    });
    expect(after.shelf, FeedShelf.updates);
    expect(after.query, 'lantern');
    expect(after.hiddenSites, {'f95zone'});
    expect(after.wanted, {'romance'});
    expect(after.unwanted, {'slowburn'});
    expect(after.anyWanted, isTrue);
    expect(after.list, isTrue, reason: 'the PC keeps its own layout');
    expect(remoteFeedFilter(changeFeedFilter(const FeedFilter(), remoteFeedFilter(after))), remoteFeedFilter(after));
    expect(changeFeedFilter(before, {'shelf': 'nonsense'}).shelf, FeedShelf.all);
  });

  test('the phone gets releases without links or paths', () {
    final c = container();
    final rows = c.read(feedRowsProvider);
    final list = remoteFeed(rows, siteName: (s) => 'Site $s');
    expect([for (final r in list) r['title']], ['Lantern Bay', 'Neon Parallel']);
    final bay = list.first;
    expect(isRemoteFeedId('${bay['id']}'), isTrue);
    expect(bay['game_id'], 'lantern');
    expect(bay['in_library'], isTrue);
    expect(bay['version'], '0.5');
    expect(bay['kind'], 'update');
    expect(bay['tags'], ['romance']);
    expect(list.last.containsKey('game_id'), isFalse);
    for (final r in list) {
      expect('$r'.contains('://') || '$r'.contains('threads/') || '$r'.contains(r'\'), isFalse);
    }
    final again = remoteFeed(rows, siteName: (s) => s, artTries: {'${bay['id']}': 1});
    expect(again.first['art'], isNot(bay['art']), reason: 'a cover that failed is asked for again');
    c.dispose();
  });
}
