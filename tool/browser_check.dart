// Drives the real embedded browser against a small local server and checks what
// the app relies on: hidden ad tabs, downloads that outlive their page, the
// browser's own downloads, the page window and that everything is let go.
//
//   flutter build windows --debug -t tool/browser_check.dart
//
// Run the result with VNP_CHECK_OUT set to a file for the report, and with
// APPDATA and LOCALAPPDATA pointing at an empty folder. It closes by itself.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/browser/app_browser.dart';
import 'package:vn_pathfinder/services/site_browser.dart';
import 'package:window_manager/window_manager.dart';

final _out = File(Platform.environment['VNP_CHECK_OUT'] ?? 'browser_check.txt');
var _failed = 0;
void _say(String s) => _out.writeAsStringSync('$s\n', mode: FileMode.append, flush: true);
void _check(String what, bool ok, [Object? detail]) {
  if (!ok) _failed++;
  _say('${ok ? 'ok  ' : 'FAIL'} $what${detail == null ? '' : '  ($detail)'}');
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
Future<bool> _until(bool Function() test, {int seconds = 12}) async {
  for (var i = 0; i < seconds * 10; i++) {
    if (test()) return true;
    await _wait(100);
  }
  return test();
}

const _size = 3 * 1024 * 1024;
final _pings = <String, int>{};
final _onceSeen = <String>{};
final _hits = <String, int>{};
late int _port;

Future<void> _serve(HttpRequest r) async {
  final res = r.response;
  if (Platform.environment['VNP_CHECK_LOG'] != null && !const ['/ping', '/favicon.ico'].contains(r.uri.path)) {
    _say('     > ${r.method} ${r.uri} from ${r.headers.value('accept-language') == null ? 'app' : 'browser'}');
  }
  final who = r.uri.queryParameters['who'] ?? '';
  try {
    switch (r.uri.path) {
      case '/ping':
        _pings[who] = (_pings[who] ?? 0) + 1;
      case '/page':
        _hits[who] = (_hits[who] ?? 0) + 1;
        res.headers.contentType = ContentType.html;
        res.write('<!doctype html><title>$who</title><body>page $who<script>'
            'setInterval(()=>fetch("/ping?who=$who"),200);</script>');
      case '/form':
        final body = await utf8.decoder.bind(r).join();
        res.headers.contentType = ContentType.html;
        res.write('<!doctype html><title>${r.method} $body ${r.headers.value('referer')?.contains('/page') ?? false}</title>');
      case '/cut':
        // Only the browser gets it, and the first two times only a part.
        if (r.headers.value('accept-language') == null) {
          res.statusCode = HttpStatus.forbidden;
          break;
        }
        final from = int.tryParse(RegExp(r'bytes=(\d+)').firstMatch(r.headers.value('range') ?? '')?[1] ?? '') ?? 0;
        final n = _hits[who] = (_hits[who] ?? 0) + 1;
        res.headers.contentType = ContentType('application', 'zip');
        res.headers.set('content-disposition', 'attachment; filename="$who.zip"');
        res.headers.set('accept-ranges', 'bytes');
        res.headers.set('etag', '"one"');
        if (from > 0) {
          res.statusCode = HttpStatus.partialContent;
          res.headers.set('content-range', 'bytes $from-${_size - 1}/$_size');
        }
        res.contentLength = _size - from;
        if (n <= 2) {
          final socket = await res.detachSocket();
          socket.add(Uint8List(_size ~/ 4));
          await socket.flush();
          await _wait(500);
          socket.destroy();
          return;
        }
        res.add(Uint8List(_size - from));
      case '/slow' || '/once':
        if (r.uri.path == '/once' && !_onceSeen.add(who)) {
          res.statusCode = HttpStatus.forbidden;
          break;
        }
        res.headers.contentType = ContentType('application', 'zip');
        res.headers.set('content-disposition', 'attachment; filename="$who.zip"');
        res.contentLength = _size;
        // About four seconds.
        for (var i = 0; i < 48; i++) {
          res.add(Uint8List(_size ~/ 48));
          await res.flush();
          await _wait(80);
        }
    }
    await res.close();
  } catch (_) {}
}

String _at(String host, String path) => 'http://$host:$_port$path';

/// Whether the page called [who] is still running.
Future<bool> _alive(String who) async {
  final before = _pings[who] ?? 0;
  await _wait(900);
  return (_pings[who] ?? 0) > before;
}

Future<int> _processes() async {
  if (!Platform.isWindows) return 0;
  final r = await Process.run('powershell', [
    '-NoProfile',
    '-Command',
    "@(Get-CimInstance Win32_Process -Filter \"Name='msedgewebview2.exe'\" | ? { \$_.CommandLine -like '*vnp-browser-check*' }).Count",
  ]);
  return int.tryParse('${r.stdout}'.trim()) ?? -1;
}

final _shown = ValueNotifier<AppBrowser?>(null);

class _Run {
  _Run(this.b, this.folder) {
    b.downloads.listen((e) {
      events.add(e);
      if (e.state != BrowserDownloadState.progress) _say('     | download ${e.id} ${e.state.name} ${e.reason}');
    });
    b.popups.listen(popups.add);
  }
  final AppBrowser b;
  final String folder;
  final events = <BrowserDownload>[];
  final popups = <BrowserPopup>[];

  Iterable<BrowserDownload> of(String name) => events.where((e) => p.basename(e.path).startsWith(name));
  bool saw(String name, BrowserDownloadState s) => of(name).any((e) => e.state == s);
  bool whole(String name) {
    final f = File(p.join(folder, '$name.zip'));
    return f.existsSync() && f.lengthSync() == _size;
  }

  Future<void> page(String who) async {
    await b.loadUrl(_at('host.localhost', '/page?who=$who'));
    await _until(() => (_pings[who] ?? 0) > 0);
  }

  Future<void> ads(String prefix, int n) async {
    for (var i = 0; i < n; i++) {
      await b.executeScript('window.open("${_at('ads$i.localhost', '/page?who=$prefix$i')}"); 1');
    }
    await _until(() => [for (var i = 0; i < n; i++) (_pings['$prefix$i'] ?? 0) > 0].every((x) => x), seconds: 8);
  }

  Future<void> get(String url) => b.executeScript(
      '(()=>{const a=document.createElement("a");a.href=${jsonEncode(url)};document.body.append(a);a.click();})(); 1');
}

const _started = BrowserDownloadState.started;
const _completed = BrowserDownloadState.completed;

Future<_Run> _fresh(String folder, {Size? pageSize}) async {
  final b = AppBrowser();
  await b.initialize(pageSize: pageSize, windowTitle: 'Check');
  await b.setDownloadFolder(folder);
  await b.keepPopupsHidden();
  await b.setStayOn(const ['host.localhost']);
  if (pageSize == null) _shown.value = b;
  return _Run(b, folder);
}

Future<void> _checks() async {
  final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
  _port = server.port;
  server.listen(_serve);
  final folder = Directory.systemTemp.createTempSync('vnp_check_').path;

  // Pages, scripts, cookies.
  var r = await _fresh(folder);
  final urls = <String>[];
  final states = <BrowserLoading>[];
  r.b.url.listen(urls.add);
  r.b.loadingState.listen(states.add);
  await r.page('first');
  _check('a page loads and scripts run', await r.b.executeScript('document.title') == 'first');
  _check('null from a script is null', await r.b.executeScript('null') == null);
  _check('address and loading are reported', urls.any((u) => u.contains('first')) && states.contains(BrowserLoading.completed));
  await r.b.executeScript('document.cookie="kept=yes; max-age=86400"; 1');

  await r.b.executeScript('document.body.innerHTML="<form method=post action=/form><input name=a value=1></form>";'
      'document.forms[0].submit(); 1');
  await _until(() => urls.last.contains('/form'));
  await _wait(300);
  final posted = await r.b.executeScript('document.title');
  _check('a form is sent as it is, with its referrer', posted == 'POST a=1 true', posted);
  await r.page('first');

  // Ads, then a download the app fetches itself.
  await r.ads('ad', 3);
  _check('three ads open out of sight', r.popups.where((e) => e.kind == 'hidden').length >= 3,
      [for (final e in r.popups) e.kind].join(' '));
  _check('the page stays where it was', await r.b.executeScript('document.title') == 'first');
  await r.b.executeScript('location.href="${_at('ads9.localhost', '/page?who=take')}"; 1');
  await _until(() => (_pings['take'] ?? 0) > 0);
  _check('and is asked for once', _hits['take'] == 1, _hits['take']);
  _check('a page taking over goes out of sight',
      await r.b.executeScript('document.title') == 'first' && r.popups.any((e) => e.kind == 'redirect'));
  await r.get(_at('127.0.0.1', '/slow?who=slow'));
  _check('the download starts', await _until(() => r.saw('slow', _started)));
  _check('it is the app that fetches it', r.of('slow').firstOrNull != null && r.of('slow').first.id >= 100000);
  await _wait(900);
  final live = <String>[];
  for (final a in ['ad0', 'ad1', 'ad2', 'take']) {
    if (await _alive(a)) live.add(a);
  }
  _check('every ad tab closed', live.isEmpty, live.join(' '));
  r.b.leave();
  await _wait(900);
  _check('leaving ends the page too', !await _alive('first'));
  _check('the download survives that', await _until(() => r.saw('slow', _completed)) && r.whole('slow'));
  await r.b.initialize();
  _shown.value = null;
  _shown.value = r.b;
  await r.page('again');
  _check('the browser starts again after leaving', await r.b.executeScript('document.title') == 'again');

  // A file the host gives out once: the browser's own download.
  await r.ads('bd', 2);
  await r.get(_at('127.0.0.1', '/once?who=once'));
  _check('a one-time file starts', await _until(() => r.saw('once', _started)));
  _check('it is the browser that saves it', r.of('once').firstOrNull != null && r.of('once').first.id < 100000);
  r.b.leave();
  await _wait(900);
  _check('its ad tabs closed', !await _alive('bd0') && !await _alive('bd1'));
  _check('it finishes after leaving', await _until(() => r.saw('once', _completed)) && r.whole('once'),
      [for (final e in r.of('once')) '${e.state.name}:${e.reason}'].toSet().join(' '));
  await _wait(900);
  _check('then its page goes', !await _alive('again'));

  // Pause, resume and cancel the browser's own.
  await r.b.initialize();
  _shown.value = null;
  _shown.value = r.b;
  await r.b.setStayOn(const ['host.localhost', '127.0.0.1']);
  await r.page('ctl');
  await r.get(_at('127.0.0.1', '/once?who=ctl'));
  await _until(() => r.saw('ctl', _started));
  final id = r.of('ctl').firstOrNull?.id ?? -99;
  await _wait(600);
  r.b.pauseDownload(id);
  await _wait(5500);
  final paused = !r.saw('ctl', _completed);
  r.b.resumeDownload(id);
  _check('pause holds it and resume finishes it', paused && await _until(() => r.saw('ctl', _completed)) && r.whole('ctl'),
      'held: $paused');
  await r.page('ctl2');
  await r.get(_at('127.0.0.1', '/once?who=held'));
  await _until(() => r.saw('held', _started));
  final held = r.of('held').firstOrNull?.id ?? -99;
  r.b.pauseDownload(held);
  await _wait(1200);
  r.b.cancelDownload(held);
  _check('cancel works on a paused one', await _until(() => r.of('held').any((e) => e.reason == 26), seconds: 5));
  await r.page('ctl3');
  await r.get(_at('127.0.0.1', '/once?who=stop'));
  await _until(() => r.saw('stop', _started));
  await _wait(600);
  r.b.cancelDownload(r.of('stop').firstOrNull?.id ?? -99);
  _check('cancel stops it',
      await _until(() => r.of('stop').any((e) => e.state == BrowserDownloadState.interrupted && e.reason == 26)));

  // A connection that drops.
  await r.page('ctl5');
  await r.get(_at('127.0.0.1', '/cut?who=cut'));
  final cutEnded = await _until(
      () => r.of('cut').any((e) => e.state == _completed || e.state == BrowserDownloadState.interrupted), seconds: 25);
  _check('a dropped connection is picked up as the same download',
      cutEnded && r.saw('cut', _completed) && r.whole('cut') && r.of('cut').map((e) => e.id).toSet().length == 1,
      '${_hits['cut']} requests, ${r.of('cut').lastOrNull?.state.name} ${r.of('cut').lastOrNull?.reason}');

  // Made inside the page, like Mega's.
  await r.page('ctl4');
  await r.b.executeScript('(()=>{const a=document.createElement("a");a.href=URL.createObjectURL(new Blob([new Uint8Array($_size)]));'
      'a.download="blob.zip";document.body.append(a);a.click();})(); 1');
  r.b.leave(keepPage: true);
  _check('a file made in the page is saved', await _until(() => r.saw('blob', _completed)) && r.whole('blob'));
  _check('and a kept page stays', await _alive('ctl4'));

  await r.b.initialize();
  // A new tab that is the host's own next step.
  await r.b.executeScript('window.open("${_at('host.localhost', '/page?who=next')}"); 1');
  await _until(() => (_pings['next'] ?? 0) > 0);
  _check("the host's own new tab opens in view", await r.b.executeScript('document.title') == 'next');

  // More ads than there is room for.
  for (var i = 0; i < 8; i++) {
    await r.b.executeScript('window.open("${_at('many$i.localhost', '/page?who=many$i')}"); 1');
  }
  await _wait(2500);
  _check('at most six ad tabs', r.popups.where((e) => e.kind == 'dropped').length == 2,
      '${r.popups.where((e) => e.kind == 'dropped').length} dropped');
  _shown.value = null;
  await r.b.dispose();
  await _wait(1500);
  final stray = [for (final f in Directory(folder).listSync()) p.basename(f.path)]..sort();
  _check('nothing unfinished is left in the folder', stray.join(' ') == 'blob.zip ctl.zip cut.zip once.zip slow.zip', stray.join(' '));

  // Sign-ins, and the page window.
  r = await _fresh(folder, pageSize: const Size(400, 800));
  var closed = 0;
  r.b.windowClosed.listen((_) => closed++);
  await r.page('window');
  final handle = r.b.window;
  _check('cookies are kept', '${await r.b.executeScript('document.cookie')}'.contains('kept=yes'));
  if (Platform.isWindows) {
    await r.b.setWindowVisible(true);
    await _wait(500);
    final ps = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      'Add-Type \'using System;using System.Runtime.InteropServices;public class W{[DllImport("user32.dll")]public static extern bool IsWindowVisible(IntPtr h);'
          '[DllImport("user32.dll")]public static extern bool PostMessage(IntPtr h,uint m,IntPtr a,IntPtr b);}\';'
          '[W]::IsWindowVisible([IntPtr]$handle);[void][W]::PostMessage([IntPtr]$handle,0x10,[IntPtr]::Zero,[IntPtr]::Zero)',
    ]);
    _check('the page has its own window', handle != null && '${ps.stdout}'.contains('True'));
    _check('the page fills it at phone size', await r.b.executeScript('Math.abs(innerWidth-400)<=2 && Math.abs(innerHeight-800)<=2') == true,
        await r.b.executeScript('innerWidth+"x"+innerHeight+"@"+devicePixelRatio'));
    _check('closing it is left to the app', await _until(() => closed == 1) && await _alive('window'));
  }
  await r.b.dispose();
  final hidden = AppBrowser(hidden: true);
  await hidden.initialize();
  await hidden.loadUrl(_at('host.localhost', '/page?who=hidden'));
  await _until(() => (_pings['hidden'] ?? 0) > 0);
  _check('a hidden page runs like a shown one', await hidden.executeScript('document.visibilityState') == 'visible');
  await hidden.dispose();

  // A page that downloads by itself, as Mega's does. The files are written
  // here, the way the browser does it for such a page.
  final site = SiteBrowser(savesInPage: (s) => s == 'mega.localhost');
  final got = <BrowserDownload>[];
  site.downloads.listen(got.add);
  var idle = 0;
  site.onIdle = () => idle++;
  await site.open(_at('mega.localhost', '/page?who=mega'), downloadFolder: folder);
  _shown.value = site.controller;
  await _until(() => (_pings['mega'] ?? 0) > 0);
  await site.controller!.executeScript('window.dlmanager={isDownloading:true}; 1');
  await _wait(2500);
  _check('a page that says it is downloading counts as busy', site.deciding);
  _shown.value = null;
  site.leave();
  await _wait(1500);
  _check('it carries on after the panel closes', await _alive('mega'));
  final target = File(p.join(folder, 'inpage.zip')), beside = File(p.join(folder, 'inpage.zip.crswap'));
  target.writeAsBytesSync(Uint8List(1000));
  beside.writeAsBytesSync(Uint8List(2000));
  await _until(() => got.isNotEmpty);
  await site.open(_at('other.localhost', '/page?who=other'), downloadFolder: folder);
  _shown.value = site.controller;
  await _until(() => (_pings['other'] ?? 0) > 0);
  await _wait(5000);
  _check('and after another page opens', await _alive('mega') && await _alive('other'));
  _check('a part of the file is not taken for all of it', got.every((e) => e.state != _completed));
  target.writeAsBytesSync(Uint8List(3000)..setAll(2978, [0x50, 0x4b, 5, 6]));
  beside.deleteSync();
  _check('the whole file is', await _until(() => got.any((e) => e.state == _completed), seconds: 10));
  for (var i = 0; i < 4 && await _alive('mega'); i++) {
    await _wait(1000);
  }
  // It still says it's downloading, so it stays.
  _check('its page stays until it says it is done', await _alive('mega') && idle == 0);
  beside.writeAsBytesSync(Uint8List(2000));
  await _until(() => got.where((e) => e.state == _started).length == 2);
  site.cancelDownload(got.last.id);
  _check('cancel ends the page and the download',
      await _until(() => got.last.reason == 26) && !await _alive('mega') && await _alive('other') && !site.deciding);
  _shown.value = null;
  await site.shutDown();

  if (Platform.isWindows) {
    final data = p.join(Platform.environment['LOCALAPPDATA']!, 'flutter_webview_windows',
        p.basenameWithoutExtension(Platform.resolvedExecutable));
    _check('sign-ins stay in the folder older versions used', Directory(data).existsSync());
    var left = await _processes();
    for (var i = 0; i < 5 && left > 0; i++) {
      await _wait(1000);
      left = await _processes();
    }
    _say('     browser processes left after everything closed: $left');
  }
  await server.close(force: true);
  Directory(folder).deleteSync(recursive: true);
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  debugPrint = (m, {wrapWidth}) => _say('     | $m');
  runApp(MaterialApp(
    home: ValueListenableBuilder<AppBrowser?>(
      valueListenable: _shown,
      builder: (_, b, _) => b == null ? const SizedBox.shrink() : b.view(),
    ),
  ));
  // For closing the app from outside: 'open' with pages open, 'opening' while
  // they start.
  final close = Platform.environment['VNP_CHECK_CLOSE'];
  if (close != null) {
    unawaited(Future(() async {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _port = server.port;
      server.listen(_serve);
      final a = AppBrowser(), b = AppBrowser(), c = AppBrowser(hidden: true);
      final all = [a.initialize(), b.initialize(pageSize: const Size(400, 800)), c.initialize()];
      if (close == 'open') {
        await Future.wait(all);
        _shown.value = a;
        await a.loadUrl(_at('host.localhost', '/page?who=a'));
        await b.loadUrl(_at('host.localhost', '/page?who=b'));
        await b.setWindowVisible(true);
        await _wait(2000);
      } else {
        await _wait(int.tryParse(close) ?? 100);
      }
      _say('ready');
      await windowManager.ensureInitialized();
      await windowManager.close();
    }));
    return;
  }
  unawaited(Future(() async {
    try {
      await _checks().timeout(const Duration(seconds: 200));
    } catch (e, s) {
      _check('ran to the end', false, '$e\n$s');
    }
    _say(_failed == 0 ? 'ALL OK' : '$_failed FAILED');
    exit(_failed == 0 ? 0 : 1);
  }));
}
