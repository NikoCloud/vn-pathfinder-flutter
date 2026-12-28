import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/browser/app_browser.dart';
import 'package:vn_pathfinder/services/browser/file_downloader.dart';

/// A host that serves one file and cuts the connection after [cutAfter] bytes
/// of each of the first [cuts] responses. [ranges] is whether it honours
/// "send me the rest from byte X".
class _Host {
  _Host({required this.body, this.cutAfter = 0, this.cuts = 0, this.ranges = true});
  final Uint8List body;
  final int cutAfter;
  int cuts;
  final bool ranges;
  String etag = '"v1"';
  final requests = <String>[];
  final cookies = <String>[];
  late HttpServer server;

  Future<Uri> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_serve);
    return Uri.parse('http://127.0.0.1:${server.port}/files/Game-1.0-pc.zip');
  }

  Future<void> _serve(HttpRequest req) async {
    final range = req.headers.value(HttpHeaders.rangeHeader);
    requests.add(range ?? 'whole');
    cookies.add(req.headers.value(HttpHeaders.cookieHeader) ?? '');
    final res = req.response;
    res.headers.set(HttpHeaders.etagHeader, etag);
    res.headers.contentType = ContentType('application', 'zip');
    var start = 0;
    final ifRange = req.headers.value('If-Range');
    if (ranges && range != null && (ifRange == null || ifRange == etag)) {
      start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)![1]!);
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-${body.length - 1}/${body.length}');
    } else if (ranges) {
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    }
    res.contentLength = body.length - start;
    if (cuts > 0) {
      cuts--;
      // Headers and part of the file, then the connection drops.
      final socket = await res.detachSocket();
      socket.add(body.sublist(start, (start + cutAfter).clamp(0, body.length)));
      await socket.flush();
      socket.destroy();
      return;
    }
    res.add(body.sublist(start));
    await res.close();
  }
}

Uint8List _file(int size) => Uint8List.fromList(List.generate(size, (i) => (i * 31 + 7) & 0xff));

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('vnp_dl_'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<List<BrowserDownload>> run(FileDownloader d, Uri url, {void Function(int id)? onStart}) async {
    final events = <BrowserDownload>[];
    final done = Completer<void>();
    d.events.listen((e) {
      events.add(e);
      if (e.state == BrowserDownloadState.completed || e.state == BrowserDownloadState.interrupted) done.complete();
    });
    final id = d.start(url: url.toString(), folder: dir.path, fileName: 'Game-1.0-pc.zip');
    onStart?.call(id);
    await done.future.timeout(const Duration(seconds: 60));
    return events;
  }

  test('a dropped connection picks up from the last byte', () async {
    final body = _file(300000);
    final host = _Host(body: body, cutAfter: 100000, cuts: 2);
    final url = await host.start();
    final d = FileDownloader(cookiesFor: (_) async => 'session=abc');
    final events = await run(d, url);
    await host.server.close(force: true);

    expect(events.last.state, BrowserDownloadState.completed);
    final saved = File(p.join(dir.path, 'Game-1.0-pc.zip'));
    expect(saved.readAsBytesSync(), body);
    expect(File('${saved.path}.part').existsSync(), isFalse);
    // Whole file once, then the rest twice: never from zero again.
    expect(host.requests, ['whole', 'bytes=100000-', 'bytes=200000-']);
    expect(host.cookies.every((c) => c == 'session=abc'), isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a host that ignores ranges starts over from zero', () async {
    final body = _file(200000);
    final host = _Host(body: body, cutAfter: 50000, cuts: 1, ranges: false);
    final url = await host.start();
    final d = FileDownloader(cookiesFor: (_) async => null);
    final events = await run(d, url);
    await host.server.close(force: true);

    expect(events.last.state, BrowserDownloadState.completed);
    expect(File(p.join(dir.path, 'Game-1.0-pc.zip')).readAsBytesSync(), body);
    expect(events.where((e) => e.state == BrowserDownloadState.restarted), isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a changed file is never joined onto the old half', () async {
    final body = _file(200000);
    final host = _Host(body: body, cutAfter: 80000, cuts: 1);
    final url = await host.start();
    final d = FileDownloader(cookiesFor: (_) async => null);
    // The host replaces the file while the connection is down.
    d.events.listen((e) {
      if (e.state == BrowserDownloadState.restarted) host.etag = '"v2"';
    });
    final events = await run(d, url);
    await host.server.close(force: true);

    expect(events.last.state, BrowserDownloadState.completed);
    expect(File(p.join(dir.path, 'Game-1.0-pc.zip')).readAsBytesSync(), body);
    // If-Range didn't match, so the host sent it whole and it started over.
    expect(host.requests.last, 'bytes=80000-');
    expect(events.where((e) => e.state == BrowserDownloadState.restarted).length, greaterThanOrEqualTo(2));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('pause and resume, and a taken name gets a new one', () async {
    File(p.join(dir.path, 'Game-1.0-pc.zip')).writeAsStringSync('already here');
    final body = _file(150000);
    final host = _Host(body: body);
    final url = await host.start();
    final d = FileDownloader(cookiesFor: (_) async => null);
    final events = await run(d, url, onStart: (id) {
      d.pause(id);
      Timer(const Duration(milliseconds: 500), () => d.resume(id));
    });
    await host.server.close(force: true);

    expect(events.last.state, BrowserDownloadState.completed);
    expect(events.last.path, p.join(dir.path, 'Game-1.0-pc (2).zip'));
    expect(File(events.last.path).readAsBytesSync(), body);
    expect(File(p.join(dir.path, 'Game-1.0-pc.zip')).readAsStringSync(), 'already here');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('cancel removes the partial file', () async {
    final host = _Host(body: _file(100000), cutAfter: 1000, cuts: 100);
    final url = await host.start();
    final d = FileDownloader(cookiesFor: (_) async => null);
    final events = await run(d, url, onStart: (id) => Timer(const Duration(milliseconds: 300), () => d.cancel(id)));
    await host.server.close(force: true);

    expect(events.last.state, BrowserDownloadState.interrupted);
    expect(events.last.reason, 26);
    expect(dir.listSync(), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('file names are made safe', () {
    expect(safeFileName('a/b\\c:d*e?.zip'), 'a_b_c_d_e_.zip');
    expect(safeFileName('My%20Game%201.0.zip'), 'My Game 1.0.zip');
    expect(safeFileName('100%.zip'), '100%.zip');
    expect(safeFileName('', fallback: 'x.rar'), 'x.rar');
  });

  test('a host that refuses a second request leaves no trace', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      r.response.statusCode = HttpStatus.forbidden;
      r.response.close();
    });
    final d = FileDownloader(cookiesFor: (_) async => null);
    final events = <BrowserDownload>[];
    d.events.listen(events.add);
    final id = await d.tryStart(url: 'http://127.0.0.1:${server.port}/a.zip', folder: dir.path);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(id, isNull);
    expect(events, isEmpty);
    expect(dir.listSync(), isEmpty);
    await server.close(force: true);
  });

  test('tryStart takes the file, unless it is another size than the browser saw', () async {
    final host = _Host(body: _file(5000));
    final url = '${await host.start()}';
    final d = FileDownloader(cookiesFor: (_) async => null);
    expect(await d.tryStart(url: url, folder: dir.path, expected: 4000), isNull);
    expect(dir.listSync(), isEmpty);
    final done = d.events.firstWhere((e) => e.state == BrowserDownloadState.completed);
    expect(await d.tryStart(url: url, folder: dir.path, expected: 5000), isNotNull);
    expect(File((await done).path).lengthSync(), 5000);
    await host.server.close(force: true);
  });
}
