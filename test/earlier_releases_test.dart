// The Feed's Earlier releases: what's listed, and moving through a long list.
// Invented games throughout.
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
    state = const LibraryState(groups: []);
  }
  @override
  Future<void> scan() async {}
}

class _UserData extends UserDataNotifier {
  _UserData(super.ref) : super(initial: const UserData());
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

  final now = DateTime(2026, 12, 25, 12);
  DateTime ago(int days) => now.subtract(Duration(days: days));

  group('what is listed', () {
    final before = ago(10);
    List<String> titles(ReleaseHistoryStore s,
            {Set<String> onFeed = const {}, Set<String> muted = const {}, Set<String> hiddenSites = const {}}) =>
        [
          for (final e in s.history.earlier(before, onFeed: onFeed, muted: muted, hiddenSites: hiddenSites))
            '${e.title} ${e.version}',
        ];

    test('older releases, newest first; recent ones wait', () {
      final s = ReleaseHistoryStore(_History());
      s.record([
        _item('Paper Cranes', '0.1', 1, ago(40)),
        _item('Paper Cranes', '0.2', 1, ago(20)),
        _item('Neon Parallel', '1.0', 2, ago(15)),
        _item('Never Checked', '1.0', 3, ago(14)),
        _item('Paper Cranes', '0.3', 1, ago(2)),
      ]);
      expect(titles(s), ['Never Checked 1.0', 'Neon Parallel 1.0', 'Paper Cranes 0.2', 'Paper Cranes 0.1']);
      expect(titles(s, muted: {feedTitleKey('Paper Cranes')}), ['Never Checked 1.0', 'Neon Parallel 1.0']);
      s.dispose();
    });

    test('a hidden site leaves only what the others have, with their date and link', () {
      final s = ReleaseHistoryStore(_History());
      s.record([
        _item('Glass Harbor', '0.5', 7, ago(30)),
        _item('Glass Harbor', '0.5', 8, ago(20), site: 'lewdcorner'),
        _item('Neon Parallel', '1.0', 2, ago(25)),
        _item('Paper Cranes', '0.2', 9, ago(15), site: 'lewdcorner'),
      ]);
      expect(titles(s), ['Paper Cranes 0.2', 'Neon Parallel 1.0', 'Glass Harbor 0.5']);
      expect(titles(s, hiddenSites: {'lewdcorner'}), ['Neon Parallel 1.0', 'Glass Harbor 0.5']);
      expect(titles(s, hiddenSites: {'f95zone'}), ['Paper Cranes 0.2', 'Glass Harbor 0.5']);
      final shared = s.history.earlier(before, hiddenSites: {'f95zone'}).last;
      expect(shared.sites.keys, ['lewdcorner']);
      expect(shared.releasedAt, ago(20));
      expect(titles(s, hiddenSites: {'f95zone', 'lewdcorner'}), isEmpty);
      expect(s.history.release('Glass Harbor', '0.5')!.sites, hasLength(2), reason: 'the history itself is untouched');
      s.dispose();
    });

    test('the same game on two sites lists every version', () {
      final s = ReleaseHistoryStore(_History());
      final here = _item('Glass Harbor', '0.5', 7, ago(20));
      final there = _item('Glass Harbor', '0.4', 8, ago(30), site: 'lewdcorner', tags: const ['Lolicon']);
      s
        ..record([here, there]);
      expect(titles(s), ['Glass Harbor 0.5', 'Glass Harbor 0.4']);
      s.dispose();
    });
  });

  test('the list follows the sites and shelf picked in the Feed', () {
    final clock = DateTime.now();
    DateTime back(int days) => clock.subtract(Duration(days: days));
    // Still on the Feed through LewdCorner, though F95Zone posted it earlier.
    final recent = _item('Glass Harbor', '0.5', 8, back(3), site: 'lewdcorner');
    final store = ReleaseHistoryStore(_History())
      ..record([
        recent,
        _item('Glass Harbor', '0.5', 7, back(14)),
        _item('Neon Parallel', '1.0', 2, back(20), extra: 'Kind: new'),
        _item('Paper Cranes', '0.2', 9, back(30), site: 'lewdcorner'),
      ]);
    final c = ProviderContainer(overrides: [
      settingsProvider.overrideWith((ref) => _Settings(const AppSettings(lockdown: true, feedEnabled: true))),
      libraryProvider.overrideWith((ref) => _Library(ref)),
      userDataProvider.overrideWith((ref) => _UserData(ref)..state = UserData(watching: {feedTitleKey('Paper Cranes')})),
      feedProvider.overrideWith((ref) => FeedNotifier.seeded(ref, FeedState(items: [recent]))),
      updateCheckProvider.overrideWith((ref) => UpdateCheckNotifier.seeded(ref)),
      releaseHistoryProvider.overrideWith((ref) => store),
    ]);
    List<String> listed(FeedFilter f) {
      c.read(feedFilterProvider.notifier).state = f;
      return [for (final e in c.read(earlierReleasesProvider)) e.title];
    }

    expect(listed(const FeedFilter()), ['Neon Parallel', 'Paper Cranes']);
    expect(listed(const FeedFilter(hiddenSites: {'lewdcorner'})), ['Glass Harbor', 'Neon Parallel'],
        reason: 'its card went with LewdCorner, so it moves down here');
    expect(listed(const FeedFilter(hiddenSites: {'f95zone'})), ['Paper Cranes']);
    expect(listed(const FeedFilter(shelf: FeedShelf.newGames)), ['Neon Parallel']);
    expect(listed(const FeedFilter(shelf: FeedShelf.updates)), ['Paper Cranes']);
    expect(listed(const FeedFilter(shelf: FeedShelf.watching)), ['Paper Cranes']);
    expect(listed(const FeedFilter(shelf: FeedShelf.myGames)), isEmpty);
    c.dispose();
  });

  testWidgets('2,400 older releases: jump down, open a month, open a game, go back up', (t) async {
    final clock = DateTime.now();
    final feed = [for (var i = 0; i < 300; i++) _item('Fresh Game $i', '0.$i', 5000 + i, clock.subtract(Duration(minutes: 40 * i)))];
    const words = ['Paper', 'Winter', 'Neon', 'Glass', 'Hollow', 'Lantern', 'Silver', 'Quiet'];
    const things = ['Harbor', 'Letters', 'Orchard', 'Parallel', 'Station', 'Tides', 'Garden'];
    final old = [
      for (var i = 0; i < 2400; i++)
        _item('${words[i % 8]} ${things[i % 7]} of ${words[i ~/ 56 % 8]} ${things[i ~/ 448 % 7]}', '0.${i % 30}', 10000 + i, clock.subtract(Duration(days: 11, minutes: 26 * i)),
            site: i % 5 == 0 ? 'lewdcorner' : 'f95zone'),
    ];
    final store = ReleaseHistoryStore(_History())
      ..record([...feed, ...old]);

    for (final (name, size) in [('large', const Size(1440, 900)), ('small', const Size(960, 600))]) {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = ProviderContainer(overrides: [
        settingsProvider.overrideWith((ref) => _Settings(const AppSettings(lockdown: true, feedEnabled: true, tutorialDone: true))),
        libraryProvider.overrideWith((ref) => _Library(ref)),
        userDataProvider.overrideWith((ref) => _UserData(ref)),
        feedProvider.overrideWith((ref) => FeedNotifier.seeded(ref, FeedState(items: feed))),
        updateCheckProvider.overrideWith((ref) => UpdateCheckNotifier.seeded(ref)),
        releaseHistoryProvider.overrideWith((ref) => ReleaseHistoryStore(store.history)),
      ]);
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
        await t.runAsync(() async {
          final image = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$dir/earlier_${name}_$what.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      for (final list in [false, true]) {
        c.read(feedFilterProvider.notifier).state = FeedFilter(list: list);
        await t.pump();
        final jump = find.text('Earlier');
        await t.ensureVisible(jump);
        await t.pump();
        await t.tap(jump);
        await t.pump();
        await t.pump();
        expect(find.text('Earlier releases').hitTestable(), findsOneWidget, reason: 'list view: $list');
        await t.tap(find.text('Back to top'));
        await t.pump();
        expect(find.text('Earlier releases').hitTestable(), findsNothing);
      }

      await t.tap(find.text('Earlier'));
      await t.pump();
      await t.pump();
      final months = groupByMonth(c.read(earlierReleasesProvider));
      expect(months.fold(0, (n, m) => n + m.$2.length), 2400);
      expect(find.text('Studio 0').hitTestable(), findsWidgets);
      await picture('open');

      // Close the newest month: the next ones come up right under it.
      await t.tap(find.text(months.first.$1));
      await t.pump();
      expect(find.text(months[1].$1).hitTestable(), findsOneWidget);
      await picture('closed');
      await t.tap(find.text(months[1].$1));
      await t.pump();
      final entry = months[1].$2.first;
      await t.tap(find.text(entry.title));
      await t.pump();
      expect(c.read(gamePageProvider)?.item?.url, entry.earliest!.value.url);

      // A site turned off: the rest of the list stays.
      c.read(gamePageProvider.notifier).state = null;
      final position = t.state<ScrollableState>(find.byType(Scrollable).first).position;
      position.jumpTo(0);
      c.read(feedFilterProvider.notifier).state = const FeedFilter(hiddenSites: {'f95zone'});
      await t.pump();
      expect(find.text('Nothing in the last ten days'), findsOneWidget);
      expect(find.text('Earlier'), findsOneWidget);
      expect(c.read(earlierReleasesProvider), hasLength(480));
      await picture('one_site');

      // Tags and search have nothing to go by here.
      for (final f in const [FeedFilter(query: 'fresh'), FeedFilter(wanted: {'romance'}), FeedFilter(unwanted: {'romance'})]) {
        c.read(feedFilterProvider.notifier).state = f;
        await t.pump();
        expect(find.text('Earlier'), findsNothing);
      }

      // The scroll bar stays in sight beside the open Filters panel (#87).
      c.read(feedFilterProvider.notifier).state = const FeedFilter();
      await t.pump();
      Future<void> drag(double x) async {
        position.jumpTo(0);
        await t.pump();
        // Scrolling shows the bar.
        position.jumpTo(1);
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        final hand = await t.startGesture(Offset(x, 5), kind: ui.PointerDeviceKind.mouse);
        await t.pump(const Duration(milliseconds: 200));
        await hand.moveBy(const Offset(0, 200));
        await t.pump();
        await hand.up();
        await t.pump(const Duration(seconds: 2));
      }

      await drag(size.width - 4);
      expect(position.pixels, greaterThan(1000), reason: 'at the edge while the panel is closed');
      position.jumpTo(0);
      await t.pump();
      await t.tap(find.text('Filters'));
      await t.pump();
      await drag(size.width - 320 - 4);
      expect(position.pixels, greaterThan(1000), reason: 'beside the panel while it is open');
      await picture('panel');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await t.pump(const Duration(seconds: 10));
    }
    store.dispose();
  });
}
