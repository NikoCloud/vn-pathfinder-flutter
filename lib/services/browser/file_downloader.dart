import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'app_browser.dart';

/// The app's own downloader. The browser gets as far as the file (sign-ins,
/// the host's page, its countdown); from the moment the file starts, it's
/// fetched here instead, with the browser's cookies and identity.
///
/// A dropped connection is picked up where it stopped: every retry is a new
/// request that asks for the rest of the file from the last byte that arrived.
/// That only works when the host allows asking for part of a file and the
/// link still works. When the host sends the whole file again instead, it
/// starts over from zero and says so (a `restarted` step).
///
/// Not every host gives the file to a second request. [tryStart] finds out
/// while the browser's own download waits, so that one can carry on instead.
///
/// The file arrives as `<name>.part` and gets its name when it's complete.
class FileDownloader {
  FileDownloader({required this.cookiesFor, this.maxTries = 8});

  /// The browser's cookies for an address, as a Cookie header. Asked per
  /// host, so a redirect to another host never carries this one's sign-in.
  final Future<String?> Function(Uri url) cookiesFor;

  /// Tries for one download, the first one included. Each new byte that
  /// arrives resets the count, so only a host that keeps failing runs out.
  final int maxTries;

  final _events = StreamController<BrowserDownload>.broadcast();
  Stream<BrowserDownload> get events => _events.stream;

  final _jobs = <int, _Job>{};

  /// Starts at 100000 so its numbers never meet a browser's.
  static var _nextId = 100000;

  bool get busy => _jobs.isNotEmpty;

  /// Starts fetching [url] into [folder] and returns its number. [fileName]
  /// is the name the host suggested; a free name is picked beside any file
  /// that's already there.
  int start({
    required String url,
    required String folder,
    String? fileName,
    String? userAgent,
    String? referer,
    String mime = '',
  }) {
    final job = _newJob(url, folder, fileName, userAgent, referer, mime);
    // A placeholder with the final name, so the name stays taken and the
    // library sees a download in progress where the file will be.
    try {
      File(job.part).createSync(recursive: true);
    } catch (_) {}
    _emit(job, BrowserDownloadState.started);
    unawaited(_run(job));
    return job.id;
  }

  /// Like [start], but only once the host has answered with the file: its
  /// number then, or null when the host refuses, sends a page, sends a file
  /// of another size than [expected], or doesn't answer within [patience].
  /// Nothing is reported or left behind for a null.
  Future<int?> tryStart({
    required String url,
    required String folder,
    String? fileName,
    String? userAgent,
    String? referer,
    String mime = '',
    int? expected,
    Duration patience = const Duration(seconds: 12),
  }) async {
    final job = _newJob(url, folder, fileName, userAgent, referer, mime);
    final accepted = job.accepted = Completer<bool>();
    job.expected = expected ?? -1;
    unawaited(_run(job));
    final timer = Timer(patience, () {
      if (accepted.isCompleted) return;
      accepted.complete(false);
      job.cancelled = true;
      job.request?.abort();
    });
    final ok = await accepted.future;
    timer.cancel();
    return ok ? job.id : null;
  }

  _Job _newJob(String url, String folder, String? fileName, String? userAgent, String? referer, String mime) {
    final uri = Uri.parse(url);
    final name = safeFileName(fileName ?? '', fallback: uri.pathSegments.isEmpty ? 'download' : uri.pathSegments.last);
    final path = freePath(folder, name);
    final job = _Job(
      id: _nextId++,
      uri: uri,
      path: path,
      mime: mime,
      headers: {
        if (userAgent != null && userAgent.isNotEmpty) HttpHeaders.userAgentHeader: userAgent,
        if (referer != null && referer.startsWith('http')) HttpHeaders.refererHeader: referer,
      },
    );
    _jobs[job.id] = job;
    return job;
  }

  void pause(int id) {
    final job = _jobs[id];
    if (job == null || job.paused) return;
    job.paused = true;
    job.request?.abort();
  }

  void resume(int id) {
    final job = _jobs[id];
    if (job == null || !job.paused) return;
    job.paused = false;
    final waiting = job.unpaused;
    job.unpaused = null;
    waiting?.complete();
  }

  void cancel(int id) {
    final job = _jobs[id];
    if (job == null) return;
    job.cancelled = true;
    job.request?.abort();
    resume(id);
  }

  /// Stops everything, for the app closing.
  void cancelAll() {
    for (final id in _jobs.keys.toList()) {
      cancel(id);
    }
  }

  Future<void> _run(_Job job) async {
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 30);
    var tries = 0;
    try {
      while (true) {
        if (job.cancelled) return _stop(job, _Reason.cancelled);
        if (job.paused) {
          job.unpaused = Completer<void>();
          await job.unpaused!.future;
          continue;
        }
        tries++;
        final before = job.received;
        try {
          final done = await _attempt(client, job);
          if (done) break;
        } on _HostRefused catch (e) {
          if (job.trying) return job.accepted!.complete(false);
          debugPrint('Downloader: ${job.uri.host} refused (${e.status})');
          return _stop(job, e.status == 403 || e.status == 401 ? _Reason.refused : _Reason.hostStopped);
        } on FileSystemException catch (e) {
          if (job.trying) return job.accepted!.complete(false);
          debugPrint('Downloader: ${e.message} ${e.path}');
          final full = (e.osError?.errorCode ?? 0) == 28 || (e.osError?.errorCode ?? 0) == 112;
          return _stop(job, full ? _Reason.diskFull : _Reason.notWritable);
        } catch (e) {
          if (job.trying) return job.accepted!.complete(false);
          if (job.cancelled) return _stop(job, _Reason.cancelled);
          if (job.paused) continue;
          debugPrint('Downloader: ${job.uri.host}: $e (try $tries, ${job.received} bytes)');
        }
        if (job.cancelled) return _stop(job, _Reason.cancelled);
        if (job.paused) continue;
        // Bytes arrived on that try: the host is still there, so the count
        // starts again.
        if (job.received > before) tries = 0;
        if (tries >= maxTries) return _stop(job, _Reason.dropped);
        _emit(job, BrowserDownloadState.restarted);
        await Future<void>.delayed(Duration(seconds: [2, 4, 8, 15, 30, 30, 30, 30][tries.clamp(1, 8) - 1]));
      }
      if (!await _publish(job)) return _stop(job, _Reason.notWritable);
      _emit(job, BrowserDownloadState.completed);
    } finally {
      client.close(force: true);
      _jobs.remove(job.id);
    }
  }

  /// Gives the file its name. An antivirus may still be holding it, so it
  /// gets a few tries.
  Future<bool> _publish(_Job job) async {
    for (var i = 0; i < 5; i++) {
      try {
        await File(job.part).rename(job.path);
        return true;
      } catch (e) {
        debugPrint('Downloader: naming the file failed: $e');
        await Future<void>.delayed(Duration(seconds: 1 + i));
      }
    }
    return false;
  }

  /// One request. True when the file is complete.
  Future<bool> _attempt(HttpClient client, _Job job) async {
    var uri = job.uri;
    HttpClientResponse? response;
    // Redirects are followed here, not by HttpClient, so each host gets its
    // own cookies and no other's.
    for (var hops = 0; hops < 10; hops++) {
      final request = await client.getUrl(uri);
      job.request = request;
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      job.headers.forEach(request.headers.set);
      final cookies = await cookiesFor(uri);
      if (cookies != null && cookies.isNotEmpty) request.headers.set(HttpHeaders.cookieHeader, cookies);
      if (job.received > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=${job.received}-');
        // Only the rest of the same file: a changed file comes back whole.
        final validator = job.etag ?? job.lastModified;
        if (validator != null) request.headers.set('If-Range', validator);
      }
      response = await request.close();
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>();
        if (location == null) throw const _HostRefused(0);
        uri = uri.resolve(location);
        continue;
      }
      break;
    }
    final r = response;
    if (r == null || r.isRedirect) throw const HttpException('Too many redirects');

    final status = r.statusCode;
    if (status == 416 && job.total > 0 && job.received >= job.total) {
      await r.drain<void>();
      return true;
    }
    if (status >= 400) {
      await r.drain<void>();
      throw _HostRefused(status);
    }

    var append = false;
    if (status == 206 && job.received > 0) {
      final range = _contentRange(r.headers.value(HttpHeaders.contentRangeHeader));
      if (range != null && range.start == job.received && (job.total <= 0 || range.total <= 0 || range.total == job.total)) {
        append = true;
      }
    }
    if (!append) {
      if (job.received > 0) {
        debugPrint('Downloader: ${uri.host} sent the whole file again; starting over');
        job.received = 0;
        _emit(job, BrowserDownloadState.restarted);
      }
      // A page where the file should be: the link has expired or the host
      // wants its page visited again.
      final type = r.headers.contentType?.mimeType ?? '';
      if (type == 'text/html' && !job.mime.contains('html')) {
        await r.drain<void>();
        throw const _HostRefused(0);
      }
      final length = status == 206
          ? (_contentRange(r.headers.value(HttpHeaders.contentRangeHeader))?.total ?? -1)
          : r.contentLength;
      job.total = length > 0 ? length : -1;
      job.etag = r.headers.value(HttpHeaders.etagHeader);
      job.lastModified = r.headers.value(HttpHeaders.lastModifiedHeader);
    }
    if (job.accepted case final accepted? when !accepted.isCompleted) {
      if (job.expected > 0 && job.total > 0 && job.expected != job.total) throw const _HostRefused(0);
      accepted.complete(true);
      _emit(job, BrowserDownloadState.started);
    } else if (job.accepted != null && job.cancelled) {
      // Too late: the browser has the download now.
      throw const _HostRefused(0);
    }

    final file = await File(job.part).open(mode: append ? FileMode.append : FileMode.write);
    var lastReport = DateTime.now();
    try {
      // A host that goes quiet for a minute is treated as a dropped
      // connection.
      await for (final chunk in r.timeout(const Duration(seconds: 60))) {
        await file.writeFrom(chunk);
        job.received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastReport).inMilliseconds >= 250) {
          lastReport = now;
          _emit(job, BrowserDownloadState.progress);
        }
      }
    } finally {
      await file.close();
    }
    _emit(job, BrowserDownloadState.progress);
    if (job.total > 0) return job.received >= job.total;
    // No size given: a stream that ended cleanly is the whole file.
    return true;
  }

  void _stop(_Job job, _Reason reason) {
    if (job.accepted != null && !job.reported) return;
    try {
      final part = File(job.part);
      if (part.existsSync()) part.deleteSync();
    } catch (_) {}
    _emit(job, BrowserDownloadState.interrupted, reason: reason.code);
  }

  void _emit(_Job job, BrowserDownloadState state, {int reason = 0}) {
    job.reported = true;
    _events.add(BrowserDownload(
      id: job.id,
      state: state,
      received: job.received,
      total: job.total,
      url: job.uri.toString(),
      path: job.path,
      mime: job.mime,
      reason: reason,
    ));
  }

  static ({int start, int total})? _contentRange(String? header) {
    final m = RegExp(r'bytes (\d+)-\d+/(\d+|\*)').firstMatch(header ?? '');
    if (m == null) return null;
    return (start: int.parse(m[1]!), total: int.tryParse(m[2]!) ?? -1);
  }
}

/// A name that's safe on every system: no path separators, no characters
/// Windows refuses, no control characters.
String safeFileName(String name, {String fallback = 'download'}) {
  String decode(String s) {
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }

  var n = decode(name).trim();
  n = n.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_');
  n = n.replaceAll(RegExp(r'^\.+'), '').trim();
  if (n.isEmpty) n = decode(fallback).replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_');
  return n.isEmpty ? 'download' : n;
}

/// [name] in [folder], or `name (2).ext` and so on when that's taken by a file
/// or a download in progress.
String freePath(String folder, String name) {
  bool taken(String path) => File(path).existsSync() || File('$path.part').existsSync();
  var path = p.join(folder, name);
  if (!taken(path)) return path;
  final ext = p.extension(name);
  final stem = p.basenameWithoutExtension(name);
  for (var i = 2; i < 1000; i++) {
    path = p.join(folder, '$stem ($i)$ext');
    if (!taken(path)) return path;
  }
  return p.join(folder, '$stem ${DateTime.now().millisecondsSinceEpoch}$ext');
}

class _Job {
  _Job({required this.id, required this.uri, required this.path, required this.mime, required this.headers});
  final int id;
  final Uri uri;
  final String path;
  final String mime;
  final Map<String, String> headers;
  String get part => '$path.part';

  int received = 0;
  int total = -1;
  String? etag;
  String? lastModified;
  bool paused = false;
  bool cancelled = false;
  Completer<void>? unpaused;
  HttpClientRequest? request;

  /// Whether the host gave the file, for [FileDownloader.tryStart].
  Completer<bool>? accepted;
  bool get trying => accepted != null && !accepted!.isCompleted;
  int expected = -1;

  /// Anything has been said about it, so its end has to be too.
  bool reported = false;
}

class _HostRefused implements Exception {
  const _HostRefused(this.status);
  final int status;
}

/// WebView2's interrupt reasons, so `downloadStopMessage` explains these the
/// same way it explains the Windows browser's.
enum _Reason {
  notWritable(2),
  diskFull(3),
  dropped(14),
  refused(20),
  hostStopped(17),
  cancelled(26);

  const _Reason(this.code);
  final int code;
}
