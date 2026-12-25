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
    List<String> titles(ReleaseHistoryStore s, {Set<String> onFeed = const {}, Set<String> muted = const {}}) =>
        [for (final e in s.history.earlier(before, onFeed: onFeed, muted: muted)) '${e.title} ${e.version}'];

    test('older releases of checked games, newest first; recent and unknown ones wait', () {
      final s = ReleaseHistoryStore(_History());
      s.record([
        _item('Paper Cranes', '0.1', 1, ago(40)),
        _item('Paper Cranes', '0.2', 1, ago(20)),
        _item('Neon Parallel', '1.0', 2, ago(15)),
        _item('Never Checked', '1.0', 3, ago(15)),
        _item('Paper Cranes', '0.3', 1, ago(2)),
      ]);
      expect(titles(s), isEmpty, reason: 'nothing checked yet');
      // One look at a thread covers every version it has had.
      s.check([
        _item('Paper Cranes', '0.3', 1, ago(2)),
        _item('Neon Parallel', '1.0', 2, ago(15)),
        _item('Never Checked', '1.0', 3, ago(15), tags: const []),
      ]);
      expect(titles(s), ['Neon Parallel 1.0', 'Paper Cranes 0.2', 'Paper Cranes 0.1']);
      expect(titles(s, muted: {feedTitleKey('Paper Cranes')}), ['Neon Parallel 1.0']);
      s.dispose();
    });

    test('a game left out on one site is left out on every site, for good', () {
      final s = ReleaseHistoryStore(_History());
      final here = _item('Glass Harbor', '0.5', 7, ago(20));
      final there = _item('Glass Harbor', '0.4', 8, ago(30), site: 'lewdcorner', tags: const ['Lolicon']);
      s
        ..record([here, there])
        ..check([here])
        ..check([there])
        ..check([_item('Glass Harbor', '0.4', 8, ago(30), site: 'lewdcorner')]);
      expect(titles(s), isEmpty);
      s.dispose();
    });

    test('a tag number without a name yet leaves the game unchecked', () {
      final s = ReleaseHistoryStore(_History());
      final row = _item('Odd Numbers', '1', 9, ago(20), extra: 'TagIds: 1, 999999');
      s
        ..record([row])
        ..check([row]);
      expect(titles(s), isEmpty);
      s.dispose();
    });

    test('the mark is saved, and survives a new version and a new rating', () {
      final h = _History()..record([_item('Paper Cranes', '0.2', 1, ago(20))]);
      h.mark({('f95zone', 1): false});
      h.record([_item('Paper Cranes', '0.2', 1, ago(20), extra: 'Rating: 4.5')]);
      final saved = ReleaseEntry.fromJson(h.entries.single.toJson());
      expect(saved.withheld, false);
      expect(ReleaseEntry.fromJson({...saved.toJson()}..remove('withheld')).withheld, isNull);
    });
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
      ..record([...feed, ...old])
      ..check([...feed, ...old]);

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

      // Filters don't reach the list, so it isn't there while one is on.
      c.read(feedFilterProvider.notifier).state = const FeedFilter(query: 'fresh');
      await t.pump();
      expect(find.text('Earlier'), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await t.pump(const Duration(seconds: 10));
    }
    store.dispose();
  });
}
