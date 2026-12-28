// Downloading from a phone (#82): the PC's own choices, the page in a window
// of its own, and the downloads it shows. Invented games, no network.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' show Size;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/models/game_group.dart';
import 'package:vn_pathfinder/models/game_version.dart';
import 'package:vn_pathfinder/providers/downloads_provider.dart';
import 'package:vn_pathfinder/providers/library_provider.dart';
import 'package:vn_pathfinder/providers/play_tracker_provider.dart';
import 'package:vn_pathfinder/providers/remote_get_provider.dart';
import 'package:vn_pathfinder/providers/settings_provider.dart';
import 'package:vn_pathfinder/providers/thread_provider.dart';
import 'package:vn_pathfinder/services/metadata_service.dart';
import 'package:vn_pathfinder/services/remote_get.dart';
import 'package:vn_pathfinder/services/site_browser.dart';
import 'package:vn_pathfinder/services/thread_parser.dart';
import 'package:vn_pathfinder/services/browser/app_browser.dart';

const _f95 = 'https://f95zone.to/threads/lantern-bay.901/';
const _lc = 'https://lewdcorner.com/threads/lantern-bay.902/';

class _Library extends LibraryNotifier {
  _Library(super.ref, List<GameGroup> groups) {
    state = LibraryState(groups: groups);
  }
  @override
  Future<void> scan() async {}
}

class _Settings extends SettingsNotifier {
  _Settings(AppSettings s) {
    state = s;
  }
  @override
  Future<void> save() async {}
}

class _Tracker extends PlayTrackerNotifier {
  _Tracker(super.ref);
  void run(String? key) => state = PlayTrackerState(runningBaseKey: key);
}

class _Browser extends SiteBrowser {
  final events = StreamController<BrowserDownload>.broadcast(sync: true);
  final opened = <(String, Size?)>[];
  final did = <String>[];
  int? hwnd;
  bool down = false;

  @override
  Stream<BrowserDownload> get downloads => events.stream;
  @override
  int? get window => hwnd;
  @override
  Future<void> open(String address, {required String downloadFolder, Size? pageSize}) async {
    opened.add((address, pageSize));
    url = address;
    hwnd = 4242;
    down = false;
    notifyListeners();
  }

  @override
  void hideWindow() {
    hwnd = null;
    notifyListeners();
  }

  @override
  void back() => did.add('back');
  @override
  void cancelDownload(int id) => did.add('cancel $id');
  @override
  void pauseDownload(int id) => did.add('pause $id');
  @override
  void resumeDownload(int id) => did.add('resume $id');
  @override
  Future<void> shutDown() async => down = true;
}

BrowserDownload _event(int id, BrowserDownloadState state, {int received = 0, String path = 'lantern.zip'}) =>
    BrowserDownload(id: id, state: state, received: received, total: 100, url: '', path: path, mime: '', reason: 0);

GameGroup _game(String version) => GameGroup(
      baseKey: 'lantern',
      displayName: 'Lantern Bay',
      versions: [
        GameVersion(
          folderName: 'lantern-$version',
          folderPath: Directory('lantern-$version'),
          baseKey: 'lantern',
          versionStr: version,
          displayName: 'Lantern Bay',
          localSaveDir: Directory('saves'),
        ),
      ],
    );

final _item = RawFeedItem(
  id: 'f95zone::901',
  source: 'f95zone',
  sourceLabel: 'F95zone',
  title: 'Lantern Bay',
  rawBody: 'Version: 0.5',
  url: _f95,
  publishedAt: DateTime(2026, 12, 1),
  author: 'nobody@example.com (Studio Tide)',
);

const _links = ThreadDownloads(links: [
  ThreadLink(host: 'MEGA', url: 'https://mega.nz/file/a', platform: 'Windows'),
  ThreadLink(host: 'Pixeldrain', url: 'https://pixeldrain.com/u/b', platform: 'Windows'),
  ThreadLink(host: 'MEGA', url: 'https://mega.nz/file/c', platform: 'Android'),
]);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('vnpf-get'));
  tearDown(() async {
    // A download saves its game's data in the background.
    for (var i = 0; i < 20 && dir.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  ({ProviderContainer c, RemoteGet get, _Browser phone, _Browser pc, List<Map<String, dynamic>> sent, _Tracker tracker}) start({
    RemoteGame? game,
    List<GameGroup> library = const [],
    bool lockdown = false,
    ThreadDownloads links = _links,
    Duration patience = const Duration(minutes: 2),
  }) {
    final phone = _Browser(), pc = _Browser();
    late _Tracker tracker;
    final c = ProviderContainer(overrides: [
      phoneBrowserProvider.overrideWith((ref) => phone),
      siteBrowserProvider.overrideWith((ref) => pc),
      libraryProvider.overrideWith((ref) => _Library(ref, library)),
      settingsProvider.overrideWith((ref) => _Settings(AppSettings(libraryDirs: [dir.path], lockdown: lockdown))),
      playTrackerProvider.overrideWith((ref) => tracker = _Tracker(ref)),
      threadProvider.overrideWith((ref, url) async => ThreadInfo(const MetadataResult(provider: 'f95zone', id: '901', title: 'Lantern Bay', developer: '', synopsis: '', coverUrl: '', screenshotUrls: [], sourceUrl: ''), links)),
    ]);
    addTearDown(c.dispose);
    final sent = <Map<String, dynamic>>[];
    final get = c.read(Provider((ref) => RemoteGet(ref,
        send: sent.add, find: (id) => id == 'feed:1' ? game ?? (title: 'Lantern Bay', version: '0.5', item: _item, group: null) : null, patience: patience)));
    c.read(playTrackerProvider);
    get.phones(true);
    sent.clear();
    return (c: c, get: get, phone: phone, pc: pc, sent: sent, tracker: tracker);
  }

  Map<String, dynamic> open(Map<String, dynamic> choices, {int platform = 0, int link = 0, String? keep}) => {
        'id': 'feed:1',
        'site': choices['site'],
        'key': choices['platforms'][platform]['links'][link]['key'],
        'keep': keep,
        'view': {'w': 390, 'h': 760},
      };

  test('the phone gets the sites, platforms and hosts, and no addresses', () async {
    final t = start();
    await t.get.choices('feed:1', null);
    final m = t.sent.last;
    expect(m['loading'], false);
    expect(m['site'], 'f95zone');
    expect([for (final p in m['platforms']) p['name']], ['Windows', 'Android']);
    expect([for (final l in m['platforms'][0]['links']) l['label']], ['MEGA', 'Pixeldrain']);
    expect(m['installed'], isNull);
    expect('$m', isNot(contains('http')));
  });

  test('a game you have offers what to do with the old version', () {
    final m = remoteGet('lantern',
        title: 'Lantern Bay',
        version: '0.5',
        sources: [(source: 'f95zone', url: _f95), (source: 'lewdcorner', url: _lc)],
        source: (source: 'lewdcorner', url: _lc),
        versions: {'f95zone': '0.5', 'lewdcorner': '0.4'},
        links: const [],
        keepOld: false,
        group: _game('0.4'));
    expect(m['warn'], true);
    expect(m['note'], contains('still has'));
    expect([for (final o in m['installed']['options']) o['id']], ['keep', 'remove']);
    expect(m['installed']['picked'], 'remove');
    // No links could be read: the thread itself is offered.
    expect(m['platforms'][0]['links'][0]['key'], remoteThreadKey);
  });

  test('the page opens in the phone\'s shape, and goes when the file starts', () async {
    final t = start();
    await t.get.choices('feed:1', null);
    await t.get.openPage(open(t.sent.last, link: 1));
    expect(t.phone.opened, [('https://pixeldrain.com/u/b', const Size(390, 760))]);
    expect(t.pc.opened, isEmpty);
    var site = t.sent.lastWhere((m) => m['t'] == 'site');
    expect((site['open'], site['hwnd'], site['host']), (true, 4242, 'pixeldrain.com'));

    t.phone.events.add(_event(1, BrowserDownloadState.started));
    await Future<void>.delayed(Duration.zero);
    site = t.sent.lastWhere((m) => m['t'] == 'site');
    expect((site['open'], site['hwnd']), (false, null));
    expect(t.phone.down, false, reason: 'the download still runs in it');

    t.phone.events.add(_event(1, BrowserDownloadState.progress, received: 40));
    await Future<void>.delayed(Duration.zero);
    final job = t.sent.lastWhere((m) => m['t'] == 'downloads')['jobs'][0];
    expect((job['title'], job['progress'], job['cancel']), ('Lantern Bay', 0.4, true));

    t.get.downloadButton(job['id'], 'cancel');
    expect(t.phone.did, ['cancel 1']);
    expect(t.pc.did, isEmpty);

    t.phone.events.add(_event(1, BrowserDownloadState.completed, received: 100));
    expect(t.phone.down, true);
  });

  test('a program file asks on the phone, and pauses in the phone\'s browser', () async {
    final t = start();
    await t.get.choices('feed:1', null);
    await t.get.openPage(open(t.sent.last));
    t.phone.events.add(_event(1, BrowserDownloadState.started, path: 'setup.exe'));
    await Future<void>.delayed(Duration.zero);
    final job = t.sent.lastWhere((m) => m['t'] == 'downloads')['jobs'][0];
    expect(job['ask'], true);
    t.get.downloadButton(job['id'], 'yes');
    expect(t.phone.did, ['pause 1', 'resume 1']);
  });

  test('the PC and a phone can download at once, with the same browser numbers', () async {
    final t = start();
    t.c.read(downloadsProvider);
    t.pc.events.add(_event(1, BrowserDownloadState.started, path: 'tides.zip'));
    await t.get.choices('feed:1', null);
    await t.get.openPage(open(t.sent.last));
    t.phone.events.add(_event(1, BrowserDownloadState.started));
    t.phone.events.add(_event(1, BrowserDownloadState.progress, received: 70));
    final jobs = t.c.read(downloadsProvider);
    expect([for (final j in jobs) j.received], [0, 70]);
    t.c.read(downloadsProvider.notifier).cancel(jobs[0]);
    expect(t.pc.did, ['cancel 1']);
    expect(t.phone.did, isEmpty);
  });

  test('no download while a game runs, and a game that starts closes the page', () async {
    final t = start();
    await t.get.choices('feed:1', null);
    final choices = t.sent.last;
    await t.get.openPage(open(choices));
    t.tracker.run('orchard');
    await Future<void>.delayed(Duration.zero);
    expect(t.sent.lastWhere((m) => m['t'] == 'site')['open'], false);
    expect(t.phone.down, true);
    await t.get.openPage(open(choices));
    expect(t.phone.opened.length, 1);
    expect(t.sent.last['error'], oneWindowNote);
  });

  test('says why when it can\'t: Lockdown, a game that\'s gone, a link that changed', () async {
    var t = start(lockdown: true);
    await t.get.choices('feed:1', null);
    expect(t.sent.last['error'], contains('Lockdown'));
    t = start();
    await t.get.choices('feed:gone', null);
    expect(t.sent.last['error'], isNotEmpty);
    await t.get.choices('feed:1', null);
    await t.get.openPage({...open(t.sent.last), 'key': 'https://elsewhere.example/'});
    expect(t.phone.opened, isEmpty);
    expect(t.sent.last['error'], contains('changed'));
  });

  test('a page left by a phone that lost its connection closes after a while', () async {
    final t = start(patience: const Duration(milliseconds: 30));
    await t.get.choices('feed:1', null);
    await t.get.openPage(open(t.sent.last));
    t.get.phones(false);
    t.get.phones(true); // back in time
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(t.phone.down, false);
    t.get.phones(false);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(t.phone.down, true);
  });
}
