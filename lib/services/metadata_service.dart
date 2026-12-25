import 'dart:convert'; // jsonDecode, jsonEncode, base64Decode
import 'thread_parser.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import '../models/feed_item.dart';
import 'package:path/path.dart' as p;
import '../utils/formatters.dart';
import 'redirect_guard.dart';
import 'scraping_service.dart';
import 'update_check_service.dart';

part 'metadata/vndb.dart';
part 'metadata/forum_search.dart';
part 'metadata/itch.dart';
part 'metadata/forum_thread.dart';

// ── Result Model ──────────────────────────────────────────────────────────────

/// A single search result from any metadata provider.
class MetadataResult {
  final String provider; // 'vndb' | 'f95zone' | 'lewdcorner' | 'itchio'
  final String id;
  final String title;
  final String developer;
  final String synopsis;
  final String coverUrl;
  final List<String> screenshotUrls;
  final String sourceUrl;
  final List<String> tags;
  final String releaseDate;

  /// Full-size image URL → a URL that loads without logging in, for previews.
  /// Set for login-only images (LewdCorner attachments); the full-size URL is
  /// still what gets downloaded, through the logged-in WebView.
  final Map<String, String> previewUrls;

  /// The forum hid this thread's images from the current account: logged out,
  /// or without the role a LewdCorner Plus game needs.
  final bool imagesLocked;

  /// Out of 5; 0 means none.
  final double rating;

  /// Creator-support URLs (Patreon, SubscribeStar, Buy Me a Coffee, etc.)
  /// found where the developer is named; the ones [foundLinks] trusts.
  final List<String> supportLinks;

  /// Every creator link the source found, with where (#43). Links from
  /// elsewhere on a page are shown in Fetch Metadata but not ticked.
  final List<FoundLink> foundLinks;

  /// Other games by the same developer linked in the thread.
  final List<OtherGameLink> otherGames;

  /// Version string read from the thread page, when present.
  final String version;

  /// An itch.io game found on a creator page whose address was only guessed
  /// from the developer's name (#46). Whoever owns that name on itch.io may
  /// not be the developer, so it's listed but never picked automatically.
  final bool unverifiedCreator;

  const MetadataResult({
    required this.provider,
    required this.id,
    required this.title,
    required this.developer,
    this.synopsis = '',
    this.coverUrl = '',
    this.screenshotUrls = const [],
    required this.sourceUrl,
    this.tags = const [],
    this.releaseDate = '',
    this.previewUrls = const {},
    this.imagesLocked = false,
    this.rating = 0,
    this.supportLinks = const [],
    this.foundLinks = const [],
    this.otherGames = const [],
    this.version = '',
    this.unverifiedCreator = false,
  });

  MetadataResult _copy({String? coverUrl, List<String>? screenshotUrls, double? rating, bool? unverifiedCreator}) =>
      MetadataResult(
        provider: provider,
        id: id,
        title: title,
        developer: developer,
        synopsis: synopsis,
        coverUrl: coverUrl ?? this.coverUrl,
        screenshotUrls: screenshotUrls ?? this.screenshotUrls,
        sourceUrl: sourceUrl,
        tags: tags,
        releaseDate: releaseDate,
        previewUrls: previewUrls,
        imagesLocked: imagesLocked,
        rating: rating ?? this.rating,
        supportLinks: supportLinks,
        foundLinks: foundLinks,
        otherGames: otherGames,
        version: version,
        unverifiedCreator: unverifiedCreator ?? this.unverifiedCreator,
      );

  /// This result marked as found on a guessed creator page.
  MetadataResult asUnverifiedCreator() => _copy(unverifiedCreator: true);

  /// This result's images as the user arranged them: [cover] in the cover
  /// spot and [removed] left out.
  MetadataResult withImages({String? cover, Set<String> removed = const {}}) {
    final images = [if (coverUrl.isNotEmpty) coverUrl, ...screenshotUrls]
        .where((url) => !removed.contains(url))
        .toList();
    if (images.isEmpty) return _copy(coverUrl: '', screenshotUrls: const []);
    final first = cover != null && images.contains(cover) ? cover : images.first;
    return _copy(coverUrl: first, screenshotUrls: images.where((url) => url != first).toList());
  }

  /// Converts this result to the .vnpf/metadata.json schema.
  Map<String, dynamic> toMetadataJson({Map<String, dynamic>? existing}) {
    final base = Map<String, dynamic>.from(existing ?? {});
    if (title.isNotEmpty) base['title'] = title;
    if (developer.isNotEmpty) base['developer'] = developer;
    if (synopsis.isNotEmpty) base['synopsis'] = synopsis;
    if (releaseDate.isNotEmpty) base['release_date'] = releaseDate;
    if (tags.isNotEmpty) base['tags_fetched'] = tags;
    if (supportLinks.isNotEmpty) {
      base['support_links'] = supportLinks;
      final discord = supportLinksFromUrls(supportLinks)
          .where((l) => l.label == 'Discord')
          .firstOrNull;
      if (discord != null) base['discord_url'] = discord.url;
    }
    if (otherGames.isNotEmpty) {
      base['other_games'] = [
        for (final g in otherGames) {'title': g.title, 'url': g.url},
      ];
    }
    base['source_url'] = sourceUrl;
    if (provider == 'vndb') base['vndb_url'] = sourceUrl;
    if (provider == 'f95zone') base['f95_url'] = sourceUrl;
    if (provider == 'lewdcorner') base['lc_url'] = sourceUrl;
    if (provider == 'itchio') base['itch_url'] = sourceUrl;
    if (provider == 'azc') base['azc_url'] = sourceUrl;
    return base;
  }
}

// ── MetadataService ───────────────────────────────────────────────────────────

class MetadataService {
  /// Screenshots kept per game, besides the cover (#65). 1.0 kept 9, from
  /// before screenshots could be told apart from banners and other post
  /// images. This only guards against a thread with hundreds of pictures.
  static const screenshotLimit = 40;

  static const _ua =
      'VN-Pathfinder/2.0 (https://github.com/NikoCloud/vn-pathfinder-flutter)';
  static const _baseHeaders = {'User-Agent': _ua};

  /// F95Zone/XenForo meta-classification tags that should NOT be stored as
  /// genre/content tags. These duplicate the app's own engine-detection and
  /// status fields, or are too generic to be useful in a VN library context.
  static const _xfMetaTags = <String>{
    // Engine names — redundant with scanner's isRenpy / metaEngine detection
    "ren'py", 'renpy', 'rpgm', 'rpg maker', 'unity', 'html', 'unreal',
    'flash', 'others', 'godot', 'java', 'twine', 'construct', 'wolf rpg',
    'tyranobuilder', 'webgl',
    // Broad type classifiers — the whole library is VNs
    'vn', 'visual novel',
    // Status terms — duplicated by the app's own status field
    'abandoned', 'completed', 'onhold', 'on hold', 'paused',
    // F95Zone moderation/release labels
    'demo', 'patch', 'fixed',
  };

  /// Whether a forum tag only names an engine, a type or a status.
  static bool isMetaTag(String tag) => _xfMetaTags.contains(tag.trim().toLowerCase());

  /// Runs [call], and once more after [delay] if it fails. A login problem
  /// isn't retried: it can't fix itself.
  static Future<T> retryOnce<T>(
    Future<T> Function() call, {
    Duration delay = const Duration(seconds: 2),
  }) async {
    try {
      return await call();
    } catch (e) {
      if (e is ScrapingException && e.message.startsWith('Not logged in')) rethrow;
      debugPrint('Retrying after: $e');
      await Future.delayed(delay);
      return call();
    }
  }


  // ── Image Download ─────────────────────────────────────────────────────────

  /// Download and save cover image and screenshots to [gameFolder]/.vnpf/.
  /// Saves at most [maxScreenshots] screenshots.
  /// [scrapingService] is optional — when provided, images from authenticated
  /// domains (F95Zone, LewdCorner) are fetched via the WebView cookie store.
  /// Returns how many images were saved, and how many of those are thumbnails.
  static Future<({int saved, int thumbnails})> downloadImages({
    required Directory gameFolder,
    required String coverUrl,
    required List<String> screenshotUrls,
    int maxScreenshots = screenshotLimit,
    Map<String, String> previewUrls = const {},
    bool useThumbnails = true,
    ScrapingService? scrapingService,
    void Function(int done, int total)? onProgress,
  }) async {
    final vnpfDir = Directory(p.join(gameFolder.path, '.vnpf'));
    vnpfDir.createSync(recursive: true);

    // A forum can lose a full-size file while its public thumbnail (what the
    // modal previews) still loads. LewdCorner's thumbnails are only about
    // 150 px tall, but a small image beats a missing one.
    var thumbnails = 0;
    Future<(List<int>, String)?> fetchImage(String url) async {
      final bytes = await _fetchImageBytes(url, scrapingService);
      if (bytes != null && bytes.isNotEmpty) return (bytes, url);
      final thumb = useThumbnails ? previewUrls[url] : null;
      if (thumb == null) return null;
      final small = await _fetchImageBytes(thumb, scrapingService);
      if (small == null || small.isEmpty) return null;
      thumbnails++;
      return (small, thumb);
    }

    final shots = screenshotUrls.take(maxScreenshots).toList();
    final total = (coverUrl.isNotEmpty ? 1 : 0) + shots.length;
    int done = 0;

    // ── Download all images, writing to temp names first ─────────────────
    // We collect what was actually written before clearing old files, so a
    // failed re-download doesn't wipe the previous pack with nothing to show.
    final written = <File>[];

    if (coverUrl.isNotEmpty) {
      try {
        final image = await fetchImage(coverUrl);
        if (image != null) {
          final f = File(p.join(vnpfDir.path, 'cover_new${_ext(image.$2)}'));
          await f.writeAsBytes(image.$1);
          written.add(f);
        } else {
          debugPrint('Cover download returned no bytes: $coverUrl');
        }
      } catch (e) {
        debugPrint('Cover download failed ($coverUrl): $e');
      }
      onProgress?.call(++done, total);
    }

    for (var i = 0; i < shots.length; i++) {
      try {
        final image = await fetchImage(shots[i]);
        if (image != null) {
          final f = File(p.join(vnpfDir.path, 'screenshot_new_${i + 1}${_ext(image.$2)}'));
          await f.writeAsBytes(image.$1);
          written.add(f);
        } else {
          debugPrint('Screenshot ${i + 1} returned no bytes: ${shots[i]}');
        }
      } catch (e) {
        debugPrint('Screenshot ${i + 1} download failed (${shots[i]}): $e');
      }
      onProgress?.call(++done, total);
    }

    // ── Only clear old pack if at least one new image was downloaded ──────
    if (written.isEmpty) {
      debugPrint('downloadImages: no images downloaded — keeping existing pack');
      return (saved: 0, thumbnails: 0);
    }

    // Replace only what was downloaded: a re-fetch that gets screenshots but
    // no cover keeps the old cover.
    final gotCover = written.any((f) => p.basename(f.path).startsWith('cover_new'));
    final gotShots = written.any((f) => p.basename(f.path).startsWith('screenshot_new'));
    try {
      for (final f in vnpfDir.listSync().whereType<File>()) {
        final name = p.basename(f.path);
        if (name.contains('_new')) continue;
        if ((gotCover && name.startsWith('cover.')) ||
            (gotShots && name.startsWith('screenshot_'))) {
          f.deleteSync();
        }
      }
    } catch (e) {
      debugPrint('Image cleanup failed: $e');
    }

    // Rename _new files to final names
    int shotIdx = 1;
    for (final f in written) {
      final name = p.basename(f.path);
      final ext  = p.extension(f.path);
      final finalName = name.startsWith('cover_new')
          ? 'cover$ext'
          : 'screenshot_${shotIdx++}$ext';
      try {
        await f.rename(p.join(vnpfDir.path, finalName));
      } catch (e) {
        debugPrint('Rename failed for $name: $e');
      }
    }
    return (saved: written.length, thumbnails: thumbnails);
  }

  /// [s] with case, spaces and punctuation removed, for comparing names.
  static String _loose(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// Whether two providers' results are the same game: the same title and the
  /// same developer ("Some Studio" and "Some Studio Productions" count). A
  /// title alone isn't enough: one link saved in Lost Daughter's metadata
  /// leads to a different game called Long Lost Daughter, and two games are
  /// called Guilty Pleasure. When unsure, the answer is no.
  static bool sameGame(MetadataResult a, MetadataResult b) {
    final devA = _loose(a.developer);
    final devB = _loose(b.developer);
    return _loose(a.title) == _loose(b.title) &&
        devA.isNotEmpty &&
        devB.isNotEmpty &&
        (devA.startsWith(devB) || devB.startsWith(devA));
  }

  /// Downloads the images of [sources].first, the source the user chose. If
  /// it can't supply full-size images, other sources for the same game (see
  /// [sameGame]) are tried too, and their full-size images replace any
  /// thumbnails. Same result as [downloadImages], for the images that ended
  /// up saved.
  static Future<({int saved, int thumbnails})> downloadBestImages({
    required Directory gameFolder,
    required List<MetadataResult> sources,
    ScrapingService? scrapingService,
    void Function(int done, int total)? onProgress,
  }) async {
    var best = (saved: 0, thumbnails: 0);
    for (final (i, source) in sources.indexed) {
      if (i > 0 && !sameGame(sources.first, source)) continue;
      final attempt = await downloadImages(
        gameFolder: gameFolder,
        coverUrl: source.coverUrl,
        screenshotUrls: source.screenshotUrls,
        previewUrls: source.previewUrls,
        useThumbnails: i == 0,
        scrapingService: scrapingService,
        onProgress: onProgress,
      );
      if (attempt.saved > 0) best = attempt;
      if (best.saved > 0 && best.thumbnails == 0) break;
    }
    return best;
  }

  /// Downloads image bytes. For authenticated domains (F95Zone / LewdCorner
  /// attachment CDNs) that require session cookies, falls back to fetching
  /// via the ScrapingService WebView cookie store using a JS fetch().
  /// XenForo attachment links (/attachments/title-png.864396/). On LewdCorner
  /// they need a logged-in session, so they can't be loaded with plain HTTP.
  static bool isLoginOnlyImage(String url) => _xfAttachmentRe.hasMatch(url);

  /// Attachment links and their public thumbnails, from a logged-out thread page.
  static Map<String, String> guestPreviews(String html) {
    final previews = <String, String>{};
    for (final a in html_parser.parse(html).querySelectorAll('.message-body a[href]')) {
      final href = (a.attributes['href'] ?? '').trim();
      final thumb = (a.querySelector('img')?.attributes['src'] ?? '').trim();
      if (isLoginOnlyImage(href) && thumb.startsWith('http')) previews[href] = thumb;
    }
    return previews;
  }

  static final _xfAttachmentRe = RegExp(r'/attachments/[^/?#]+\.\d+/?(\?|$)');

  /// Image bytes for previewing a login-only image (see [isLoginOnlyImage]),
  /// fetched through the logged-in WebView when plain HTTP is refused.
  static Future<Uint8List?> fetchImageBytes(
      String url, ScrapingService? scraping) async {
    final bytes = await _fetchImageBytes(url, scraping);
    if (bytes == null) return null;
    return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  }

  /// Distinguishes concurrent WebView image fetches' result slots.
  static int _webFetchSeq = 0;

  static Future<List<int>?> _fetchImageBytes(
      String url, ScrapingService? scraping) async {
    // First: try a plain HTTP request (works for public CDNs, VNDB, itch.io)
    try {
      final resp = await http
          .get(Uri.parse(url), headers: {
            ..._baseHeaders,
            'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
            'Referer': _refererFor(url),
          })
          .timeout(const Duration(seconds: 20));
      // Only accept the response if it's actually an image — servers that require
      // auth often return 200 + HTML login page instead of 403.
      final ct = resp.headers['content-type'] ?? '';
      if (resp.statusCode == 200 &&
          resp.bodyBytes.isNotEmpty &&
          ct.contains('image/')) {
        return resp.bodyBytes;
      }
      debugPrint('Image HTTP fetch: status=${resp.statusCode} content-type=$ct url=$url');
      // Fall through to WebView if scraping is available
      if (scraping == null) return null;
    } catch (e) {
      debugPrint('Image HTTP fetch error ($url): $e');
      if (scraping == null) return null;
    }

    // The signed-in browser only fetches the forums' own images. A post can
    // link a picture from anywhere, and the browser shouldn't be sent to an
    // unknown site with your sign-ins on board; the 2026-12 logs had every
    // fallback on the forums anyway.
    if (!isForumSite(siteOf(url))) return null;

    // Fallback: use the WebView which carries session cookies.
    // IMPORTANT: we evaluate JS on the SAME ORIGIN as the image URL so the
    // fetch is same-origin (no CORS). XenForo sets cookies on .f95zone.to
    // (with leading dot), so the subdomain attachments.f95zone.to shares them.
    try {
      if (!scraping.isInitialized) return null;
      // WebView2's executeScript doesn't wait for promises — an async IIFE
      // comes back as an empty object — so start the fetch with its result
      // parked in a page global, then poll for it.
      final slot = 'f${_webFetchSeq++}';
      final startJs = '''
(() => {
  const slots = window.__vnpFetch = window.__vnpFetch || {};
  slots['$slot'] = null;
  (async () => {
    try {
      const r = await fetch(${_jsString(url)}, {credentials: 'include'});
      if (!r.ok) { slots['$slot'] = 'ERR:' + r.status; return; }
      const ct = r.headers.get('content-type') || '';
      if (!ct.startsWith('image/')) { slots['$slot'] = 'ERR:ct:' + ct; return; }
      const buf = await r.arrayBuffer();
      const bytes = new Uint8Array(buf);
      const chunkSize = 8192;
      let bin = '';
      for (let i = 0; i < bytes.byteLength; i += chunkSize) {
        bin += String.fromCharCode.apply(null, bytes.subarray(i, i + chunkSize));
      }
      slots['$slot'] = btoa(bin);
    } catch (e) { slots['$slot'] = 'ERR:' + String(e); }
  })();
  return 'started';
})()
''';
      final pollJs = '''
(() => {
  const slots = window.__vnpFetch;
  if (!slots || !('$slot' in slots)) return 'ERR:page changed';
  const v = slots['$slot'];
  if (v === null) return null;
  delete slots['$slot'];
  return v;
})()
''';
      // Evaluate on the image's own origin so the fetch is same-origin (no CORS).
      final base = _siteBaseUrl(url);
      debugPrint('WebView image fetch: base=$base url=$url');
      // Started and collected in one turn on the browser: a Feed page queued
      // in between used to navigate away mid-download and lose it (#59).
      final result = await scraping.holdOnOrigin<String?>(base, (run) async {
        await run(startJs);
        final deadline = DateTime.now().add(const Duration(seconds: 30));
        while (DateTime.now().isBefore(deadline)) {
          await Future.delayed(const Duration(milliseconds: 150));
          final r = await run(pollJs);
          if (r is String) return r;
        }
        return null;
      });
      if (result == null) {
        debugPrint('WebView image fetch timed out for $url');
      } else if (result.startsWith('ERR:')) {
        debugPrint('WebView image fetch JS error ($url): $result');
      } else if (result.isNotEmpty) {
        return base64Decode(result);
      } else {
        debugPrint('WebView image fetch returned no data for $url');
      }
    } catch (e) {
      debugPrint('WebView image fetch failed ($url): $e');
    }
    return null;
  }

  /// [url] as a signed-out visitor sees it, read by the app's browser on the
  /// page's own site with no cookies sent. For forum pages that turn away
  /// plain requests. Null when it can't be read.
  static Future<String?> readSignedOut(String url, ScrapingService scraping) async {
    if (!isForumSite(siteOf(url))) return null;
    try {
      if (!scraping.isInitialized) return null;
      final slot = 'f${_webFetchSeq++}';
      final startJs = '''
(() => {
  const slots = window.__vnpFetch = window.__vnpFetch || {};
  slots['$slot'] = null;
  (async () => {
    try {
      const r = await fetch(${_jsString(url)}, {credentials: 'omit'});
      slots['$slot'] = r.ok ? 'OK:' + await r.text() : 'ERR:' + r.status;
    } catch (e) { slots['$slot'] = 'ERR:' + String(e); }
  })();
  return 'started';
})()
''';
      final pollJs = '''
(() => {
  const slots = window.__vnpFetch;
  if (!slots || !('$slot' in slots)) return 'ERR:page changed';
  const v = slots['$slot'];
  if (v === null) return null;
  delete slots['$slot'];
  return v;
})()
''';
      final result = await scraping.holdOnOrigin<String?>(_siteBaseUrl(url), (run) async {
        await run(startJs);
        final deadline = DateTime.now().add(const Duration(seconds: 20));
        while (DateTime.now().isBefore(deadline)) {
          await Future.delayed(const Duration(milliseconds: 150));
          final r = await run(pollJs);
          if (r is String) return r;
        }
        return null;
      });
      if (result != null && result.startsWith('OK:')) return result.substring(3);
      debugPrint('Signed-out read failed ($url): ${result ?? 'timed out'}');
    } catch (e) {
      debugPrint('Signed-out read failed ($url): $e');
    }
    return null;
  }

  static String _siteBaseUrl(String url) {
    try {
      final uri = Uri.parse(url);
      return '${uri.scheme}://${uri.host}/';
    } catch (_) {
      return url;
    }
  }

  static String _refererFor(String url) {
    try {
      final uri = Uri.parse(url);
      return '${uri.scheme}://${uri.host}/';
    } catch (_) {
      return '';
    }
  }

  /// [s] as a JS string literal. JSON's escaping covers every character
  /// that could end the literal early (quotes, backslashes, line breaks).
  static String _jsString(String s) => jsonEncode(s);

  static String _ext(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.png')) return '.png';
    if (path.endsWith('.webp')) return '.webp';
    // XenForo attachment links carry the extension in the slug:
    // /attachments/title3-png.864396/
    final slugExt = RegExp(r'-(png|webp)\.\d+/?$').firstMatch(path);
    if (slugExt != null) return '.${slugExt.group(1)}';
    return '.jpg';
  }
}
