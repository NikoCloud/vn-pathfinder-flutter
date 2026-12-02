// The browser numbers downloads from 1 again each time it's recreated. The
// dock must keep a finished download apart from a new one with the same
// browser number: no shared progress, and closing one card leaves the other.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/providers/downloads_provider.dart';
import 'package:webview_windows/webview_windows.dart';

WebviewDownload _event(int id, WebviewDownloadState state, {int received = 0, String path = 'game.zip'}) =>
    WebviewDownload(id: id, state: state, received: received, total: 100, url: '', path: path, mime: '', reason: 0);

void main() {
  test('two downloads with the same browser number stay separate in the dock', () async {
    final events = StreamController<WebviewDownload>();
    final c = ProviderContainer(overrides: [
      downloadsProvider.overrideWith((ref) => DownloadsNotifier(ref, downloads: events.stream)),
    ]);
    addTearDown(() {
      c.dispose();
      events.close();
    });
    final dock = c.read(downloadsProvider.notifier);
    Future<void> send(WebviewDownload e) async {
      events.add(e);
      await Future<void>.delayed(Duration.zero);
    }

    await send(_event(1, WebviewDownloadState.started, path: 'first.zip'));
    await send(_event(1, WebviewDownloadState.progress, received: 100, path: 'first.zip'));
    // The browser was recreated: the next download is number 1 again.
    await send(_event(1, WebviewDownloadState.started, path: 'third.zip'));
    await send(_event(1, WebviewDownloadState.progress, received: 30, path: 'third.zip'));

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
    final events = StreamController<WebviewDownload>();
    final c = ProviderContainer(overrides: [
      downloadsProvider.overrideWith((ref) => DownloadsNotifier(ref, downloads: events.stream)),
    ]);
    addTearDown(() {
      c.dispose();
      events.close();
    });
    c.read(downloadsProvider.notifier);
    events.add(_event(7, WebviewDownloadState.progress, received: 50));
    await Future<void>.delayed(Duration.zero);
    expect(c.read(downloadsProvider), isEmpty);
  });
}
