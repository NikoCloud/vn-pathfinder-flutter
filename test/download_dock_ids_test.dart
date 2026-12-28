// The browser numbers downloads from 1 again each time it's recreated. The
// dock must keep a finished download apart from a new one with the same
// browser number: no shared progress, and closing one card leaves the other.
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/providers/downloads_provider.dart';
import 'package:vn_pathfinder/services/browser/app_browser.dart';

BrowserDownload _event(int id, BrowserDownloadState state, {int received = 0, String path = 'game.zip'}) =>
    BrowserDownload(id: id, state: state, received: received, total: 100, url: '', path: path, mime: '', reason: 0);

void main() {
  test('two downloads with the same browser number stay separate in the dock', () async {
    final events = StreamController<BrowserDownload>();
    final c = ProviderContainer(overrides: [
      downloadsProvider.overrideWith((ref) => DownloadsNotifier(ref, downloads: events.stream)),
    ]);
    addTearDown(() {
      c.dispose();
      events.close();
    });
    final dock = c.read(downloadsProvider.notifier);
    Future<void> send(BrowserDownload e) async {
      events.add(e);
      await Future<void>.delayed(Duration.zero);
    }

    await send(_event(1, BrowserDownloadState.started, path: 'first.zip'));
    await send(_event(1, BrowserDownloadState.progress, received: 100, path: 'first.zip'));
    // The browser was recreated: the next download is number 1 again.
    await send(_event(1, BrowserDownloadState.started, path: 'third.zip'));
    await send(_event(1, BrowserDownloadState.progress, received: 30, path: 'third.zip'));

    var jobs = c.read(downloadsProvider);
    expect(jobs.length, 2);
    expect(jobs[0].id, isNot(jobs[1].id));
    expect(jobs[0].received, 100);
    expect(jobs[1].received, 30);

    dock.dismiss(jobs[1]);
    jobs = c.read(downloadsProvider);
    expect(jobs[0].docked, isTrue);
    expect(jobs[1].docked, isFalse);
  });

  test('events for a download the dock never saw start are ignored', () async {
    final events = StreamController<BrowserDownload>();
    final c = ProviderContainer(overrides: [
      downloadsProvider.overrideWith((ref) => DownloadsNotifier(ref, downloads: events.stream)),
    ]);
    addTearDown(() {
      c.dispose();
      events.close();
    });
    c.read(downloadsProvider.notifier);
    events.add(_event(7, BrowserDownloadState.progress, received: 50));
    await Future<void>.delayed(Duration.zero);
    expect(c.read(downloadsProvider), isEmpty);
  });

  test('a program file waits for the user before downloading', () async {
    final events = StreamController<BrowserDownload>();
    final c = ProviderContainer(overrides: [
      downloadsProvider.overrideWith((ref) => DownloadsNotifier(ref, downloads: events.stream)),
    ]);
    addTearDown(() {
      c.dispose();
      events.close();
    });
    final dock = c.read(downloadsProvider.notifier);
    Future<void> send(BrowserDownload e) async {
      events.add(e);
      await Future<void>.delayed(Duration.zero);
    }

    expect(isProgramFile(r'C:\lib\Setup.EXE'), isTrue);
    expect(isProgramFile('game.zip'), isFalse);
    expect(isProgramFile('game-1.0-pc.rar'), isFalse);
    expect(isProgramFile('setup.exe.'), isTrue, reason: 'Windows drops the trailing dot');
    expect(isProgramFile('setup.exe . '), isTrue);
    expect(isProgramFile('game.iso'), isTrue);

    await send(_event(1, BrowserDownloadState.started, path: 'Setup.exe'));
    await send(_event(2, BrowserDownloadState.started, path: 'game.zip'));
    var jobs = c.read(downloadsProvider);
    expect(jobs[0].stage, JobStage.asking);
    expect(jobs[0].active, isTrue);
    expect(jobs[1].stage, JobStage.downloading);

    dock.answer(jobs[0], download: true);
    expect(c.read(downloadsProvider)[0].stage, JobStage.downloading);

    await send(_event(3, BrowserDownloadState.started, path: 'free_gift.scr'));
    jobs = c.read(downloadsProvider);
    expect(jobs[2].stage, JobStage.asking);
    dock.answer(jobs[2], download: false);
    // Cancelled in the browser, which then reports it interrupted.
    await send(_event(3, BrowserDownloadState.interrupted, path: 'free_gift.scr'));
    expect(c.read(downloadsProvider)[2].stage, JobStage.failed);

    // A small program finishes before the pause reaches the browser: it still
    // waits for the answer, and Cancel deletes it.
    final tmp = Directory.systemTemp.createTempSync('vnpf_dock');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final exe = File('${tmp.path}${Platform.pathSeparator}tiny.bat')..writeAsStringSync('@echo off');
    await send(_event(4, BrowserDownloadState.started, path: exe.path));
    await send(_event(4, BrowserDownloadState.completed, path: exe.path, received: 9));
    jobs = c.read(downloadsProvider);
    expect(jobs[3].stage, JobStage.asking, reason: 'not marked saved behind your back');
    dock.answer(jobs[3], download: false);
    expect(c.read(downloadsProvider)[3].stage, JobStage.failed);
    expect(exe.existsSync(), isFalse);
  });
}
