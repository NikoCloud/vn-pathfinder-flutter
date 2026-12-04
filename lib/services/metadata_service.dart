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

  // ── VNDB ───────────────────────────────────────────────────────────────────

  /// Search VNDB for visual novels matching [query].
  /// No authentication required. Works in lockdown=OFF.
  /// Failures throw, so the fetch modal shows them instead of "No results".
  static Future<List<MetadataResult>> searchVndb(String query) async {
    final body = jsonEncode({
      'filters': ['search', '=', query],
      'fields':
          'title, alttitle, developers.name, developers.extlinks.url, '
          'extlinks.url, description, image.url, screenshots.url, released, '
          'tags.name, rating',
      'results': 15,
      'sort': 'searchrank',
    });
    final resp = await http
        .post(
          Uri.parse('https://api.vndb.org/kana/vn'),
          headers: {..._baseHeaders, 'Content-Type': 'application/json'},
          body: body,
        )
        .timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200) {
      debugPrint('VNDB API error ${resp.statusCode}: ${resp.body}');
      throw ScrapingException('VNDB API error ${resp.statusCode}.');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final results = (data['results'] as List?) ?? [];
    return results
        .map((r) => _parseVndbResult(r as Map<String, dynamic>))
        .toList();
  }

  static MetadataResult _parseVndbResult(Map<String, dynamic> r) {
    final id = (r['id'] as String?) ?? '';
    final title = (r['title'] as String?) ?? '';
    final devs = (r['developers'] as List?)
            ?.map((d) => ((d as Map)['name'] as String?) ?? '')
            .where((n) => n.isNotEmpty)
            .toList() ??
        [];
    final developer = devs.join(', ');

    // Strip VNDB BBCode markup
    var synopsis = (r['description'] as String?) ?? '';
    synopsis = synopsis
        .replaceAll(RegExp(r'\[/?[^\]]+\]'), '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();

    final image = r['image'] as Map?;
    final coverUrl = (image?['url'] as String?) ?? '';

    final screenshotUrls = ((r['screenshots'] as List?) ?? [])
        .map((s) => ((s as Map)['url'] as String?) ?? '')
        .where((u) => u.isNotEmpty)
        .take(screenshotLimit)
        .toList();

    final tags = ((r['tags'] as List?) ?? [])
        .map((t) => ((t as Map)['name'] as String?) ?? '')
        .where((t) => t.isNotEmpty)
        .take(20)
        .toList();

    final extUrls = <String>[
      for (final d in (r['developers'] as List?) ?? const [])
        if (d is Map)
          for (final l in (d['extlinks'] as List?) ?? const [])
            if (l is Map && l['url'] is String) l['url'] as String,
      for (final l in (r['extlinks'] as List?) ?? const [])
        if (l is Map && l['url'] is String) l['url'] as String,
    ];
    final supportLinks = supportLinksFromUrls(extUrls).map((l) => l.url).toList();

    return MetadataResult(
      foundLinks: [for (final u in supportLinks) (url: u, where: LinkWhere.creatorRecord)],
      provider: 'vndb',
      id: id,
      title: title,
      rating: ((r['rating'] as num?)?.toDouble() ?? 0) / 20,
      developer: developer,
      synopsis: synopsis,
      coverUrl: coverUrl,
      screenshotUrls: screenshotUrls,
      sourceUrl: 'https://vndb.org/$id',
      tags: tags,
      releaseDate: (r['released'] as String?) ?? '',
      supportLinks: supportLinks,
    );
  }

  // ── XenForo forums (F95Zone, LewdCorner, Azkosel's Corner) ────────────────

  /// Search F95Zone for games. Requires a logged-in session.
  /// Uses [scrapingService] to bypass Cloudflare.
  static Future<List<MetadataResult>> searchF95Zone(
    String query,
    ScrapingService scrapingService,
  ) {
    return _searchXenforo(
      query,
      scrapingService,
      provider: 'f95zone',
      siteName: 'F95Zone',
      baseUrl: 'https://f95zone.to',
      nodes: const [2], // Adult Games forum
      loginRequired: true,
    );
  }

  /// Search LewdCorner for games. Node 6 is the master Games forum;
  /// child_nodes includes sub-forums like AI/Plus games. Works logged out.
  static Future<List<MetadataResult>> searchLewdCorner(
    String query,
    ScrapingService scrapingService,
  ) {
    return _searchXenforo(
      query,
      scrapingService,
      provider: 'lewdcorner',
      siteName: 'LewdCorner',
      baseUrl: 'https://lewdcorner.com',
      nodes: const [6],
      loginRequired: false,
    );
  }

  /// Search Azkosel's Corner for games: the regular games forum (node 13)
  /// and the forbidden games forum (node 32) in one query. Members only.
  static Future<List<MetadataResult>> searchAzkosel(
    String query,
    ScrapingService scrapingService,
  ) {
    return _searchXenforo(
      query,
      scrapingService,
      provider: 'azc',
      siteName: "Azkosel's Corner",
      baseUrl: 'https://azkoselscorner.com',
      nodes: const [13, 32],
      loginRequired: true,
    );
  }

  /// Shared XenForo title search. Failures throw (the fetch modal shows the
  /// message) so they aren't mistaken for "No results".
  static Future<List<MetadataResult>> _searchXenforo(
    String query,
    ScrapingService scrapingService, {
    required String provider,
    required String siteName,
    required String baseUrl,
    required List<int> nodes,
    required bool loginRequired,
  }) async {
    // Build URL manually — Uri.https percent-encodes [] brackets which XenForo doesn't decode.
    // c[title_only]=1 is critical: without it XenForo searches post bodies and returns
    // discussion threads instead of game listings.
    final nodeParams = [
      for (var i = 0; i < nodes.length; i++) '&c[nodes][$i]=${nodes[i]}',
    ].join();
    final url = '$baseUrl/search/search'
        '?keywords=${Uri.encodeQueryComponent(query)}'
        '&t=post'
        '&o=relevance'
        '$nodeParams'
        '&c[child_nodes]=1'
        '&c[title_only]=1';

    final html = await scrapingService.getString(url);
    if (html.isEmpty) throw ScrapingException('$siteName returned an empty page.');

    var results = _parseXenforoSearchHtml(html, provider: provider, baseUrl: baseUrl);
    debugPrint('$siteName search "$query": ${results.length} results');

    // An exact title goes first: a game's chat thread carries the same
    // bracket tags and can rank above the game, and the first result gets
    // picked automatically.
    final wanted = _loose(query);
    results = [
      ...results.where((r) => _loose(r.title) == wanted),
      ...results.where((r) => _loose(r.title) != wanted),
    ];

    // XenForo flags every page with data-logged-in. A members-only search that
    // comes back logged out is a login problem, not "no results".
    if (results.isEmpty && loginRequired && html.contains('data-logged-in="false"')) {
      throw ScrapingException('Not logged in to $siteName — log in from Settings → Network.');
    }
    return results;
  }

  /// Game threads matching [query] on LewdCorner or Azkosel's Corner, as Feed
  /// rows (#58): title, the version and developer from the thread title's
  /// tags, and the link. Forum search results carry no release date, so the
  /// Feed dates them the way it does any undated row, by reading the thread.
  static Future<List<RawFeedItem>> searchForumForFeed(String site, String query, ScrapingService scraping) async {
    final (baseUrl, nodes, label) = switch (site) {
      'lewdcorner' => ('https://lewdcorner.com', const [6], 'LewdCorner'),
      'azc' => ('https://azkoselscorner.com', const [13, 32], "Azkosel's Corner"),
      _ => throw ArgumentError(site),
    };
    final nodeParams = [for (var i = 0; i < nodes.length; i++) '&c[nodes][$i]=${nodes[i]}'].join();
    final url = '$baseUrl/search/search?keywords=${Uri.encodeQueryComponent(query)}&t=post&o=relevance'
        '$nodeParams&c[child_nodes]=1&c[title_only]=1';
    final html = await scraping.getString(url);
    final doc = html_parser.parse(html);
    final out = <RawFeedItem>[];
    for (final el in doc.querySelectorAll('li.block-row')) {
      final a = el.querySelector('h3.contentRow-title a');
      if (a == null) continue;
      final raw = _threadTitleText(a);
      final tags = [for (final m in RegExp(r'\[([^\]]+)\]').allMatches(raw)) m.group(1)!.trim()];
      // Only game threads: they carry [version] [developer] in the title.
      final version = tags.firstWhere((t) => RegExp(r'^(v|ver\.?|version|ch\.?|ep\.?|\d)', caseSensitive: false).hasMatch(t) || t.toLowerCase() == 'final',
          orElse: () => '');
      if (version.isEmpty) continue;
      final developer = tags.length > 1 && tags.last != version ? tags.last : '';
      final href = a.attributes['href'] ?? '';
      if (href.isEmpty) continue;
      final link = href.startsWith('http') ? href : '$baseUrl$href';
      out.add(RawFeedItem(
        id: '$site::$link',
        source: site,
        sourceLabel: label,
        title: _cleanXenforoTitle(raw),
        rawBody: ['Version: $version', if (developer.isNotEmpty) 'Developer: $developer'].join('\n'),
        url: link,
        author: developer,
        channelName: 'Search - $label',
      ));
    }
    return out;
  }

  static List<MetadataResult> _parseXenforoSearchHtml(
    String body, {
    required String provider,
    required String baseUrl,
  }) {
    final doc = html_parser.parse(body);
    final gameThreads = <MetadataResult>[];
    final otherThreads = <MetadataResult>[];

    void add(Element titleEl) {
      final rawTitle = _threadTitleText(titleEl);
      final title = _cleanXenforoTitle(rawTitle);
      final href = titleEl.attributes['href'] ?? '';
      if (title.isEmpty || href.isEmpty) return;
      // Developer is NOT reliably available in search result cards — the meta
      // line shows the thread poster. fetchThreadDetails() fills it in.
      final result = MetadataResult(
        provider: provider,
        id: href,
        title: title,
        developer: '',
        sourceUrl: href.startsWith('http') ? href : '$baseUrl$href',
      );
      // Game threads carry [version] [developer] tags in their titles; stray
      // threads that share the name (e.g. a bare "club-detention") don't.
      // Listing game threads first keeps auto-pick on the real one.
      (RegExp(r'\[[^\]]+\]').hasMatch(rawTitle) ? gameThreads : otherThreads).add(result);
    }

    // XenForo 2.x search result rows (li.block-row)
    for (final el in doc.querySelectorAll('li.block-row')) {
      final titleEl = el.querySelector('h3.contentRow-title a');
      if (titleEl != null) add(titleEl);
    }

    // Fallback: thread list pattern (div.structItem--thread)
    if (gameThreads.isEmpty && otherThreads.isEmpty) {
      for (final el in doc.querySelectorAll('div.structItem--thread')) {
        final titleEl = el.querySelector('div.structItem-title a[data-tp-primary]') ??
            el.querySelector('div.structItem-title a');
        if (titleEl != null) add(titleEl);
      }
    }

    return [...gameThreads, ...otherThreads];
  }

  /// A thread title's text without its prefix labels (spans) or theme icons —
  /// LewdCorner puts an `<i><svg><title>discussion</title></svg></i>` icon in
  /// the thread H1. Bracket tags are kept; whitespace is collapsed.
  static String _threadTitleText(Element el) {
    final copy = el.clone(true);
    for (final junk in copy.querySelectorAll('span, i, svg')) {
      junk.remove();
    }
    return copy.text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Strip XenForo prefix labels and bracket tags from a raw thread title.
  ///
  /// Two passes:
  ///   1. Strip all [bracketed] content (version numbers, dev names, engine tags).
  ///   2. Iteratively strip known prefix words from the front — these appear as
  ///      plain text when the site renders prefixes outside of <span> elements.
  ///
  /// e.g. "Ren'Py AI VN Female Muscle Leveling [v1.5] [FMG XP]"
  ///   → "Female Muscle Leveling"
  static String _cleanXenforoTitle(String raw) {
    // Pass 1: strip [bracketed] content
    var t = raw.replaceAll(RegExp(r'\s*\[[^\]]*\]'), '').trim();
    // Pass 2: strip known prefix words from the front (iterative — multiple prefixes)
    bool changed = true;
    while (changed && t.isNotEmpty) {
      changed = false;
      for (final prefix in _xfTitlePrefixes) {
        if (t.toLowerCase().startsWith('$prefix ')) {
          t = t.substring(prefix.length).trim();
          changed = true;
          break; // restart from the top of the prefix list
        }
      }
    }
    return t;
  }

  // ── itch.io ────────────────────────────────────────────────────────────────

  static final _itchSuffixNoise = RegExp(
    r'\s*(?:\((?:nsfw|18\+|adult|sfw|demo|free|prototype|win|mac|linux|pc|android)\)|'
    r'\[(?:nsfw|18\+|adult|sfw|demo|free|prototype|v?\d+(?:\.\d+)*[^\]]*)\]|'
    r'\b(?:v\d+(?:\.\d+)+[a-z]?)\b)\s*',
    caseSensitive: false,
  );

  static final _itchExtraWords = RegExp(
    r'\b(?:tradu[cç][aã]o|translation|espanol|espa[nñ]ol|rus|russian|deutsch|'
    r'français|francais|voice\s*mod|mod\s*menu|walkthrough|guide|soundtrack|'
    r'ost|bgms?|artbook|wallpaper|manual|patch)\b',
    caseSensitive: false,
  );

  static final _studioSuffix = RegExp(
    r'\b(?:games?|studios?|productions?|entertainment|interactive|works|'
    r'creations?|media|team|dev|official|inc|llc|ltd)\b',
    caseSensitive: false,
  );

  /// Strips `(NSFW)`, `[18+]`, `[Demo]`, and version tags from an itch.io title.
  static String cleanItchTitle(String raw) {
    var t = raw
        .replaceAll(RegExp(r'\s+by\s+[^|–—-]+$', caseSensitive: false), '')
        .replaceAll(_itchSuffixNoise, ' ')
        .replaceAll(RegExp(r'[\s\-–—:|]+$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return t.isEmpty ? raw.trim() : t;
  }

  static String _looseDev(String s) {
    final cleaned = cleanDeveloperName(s);
    final stripped = cleaned.replaceAll(_studioSuffix, ' ');
    final core = _loose(stripped);
    return core.isNotEmpty ? core : _loose(cleaned);
  }

  /// Subdomain of a `https://<creator>.itch.io/...` URL, or empty string.
  static String _itchSubdomain(String url) {
    final host = (Uri.tryParse(url.trim())?.host ?? '').toLowerCase();
    if (!host.endsWith('.itch.io') || host == 'www.itch.io' || host == 'itch.io') {
      return '';
    }
    return host.substring(0, host.length - '.itch.io'.length);
  }

  /// Whether two developer names or handles refer to the same creator.
  static bool sameDeveloper(String a, String b) {
    final devA = _looseDev(a);
    final devB = _looseDev(b);
    if (devA.isEmpty || devB.isEmpty) return false;
    if (devA == devB) return true;
    final shorter = devA.length < devB.length ? devA.length : devB.length;
    return shorter >= 4 && (devA.startsWith(devB) || devB.startsWith(devA));
  }

  /// Whether an itch.io candidate [r] genuinely matches [query] (and [developer]
  /// / [hintUrls] when known), used to rank results and gate auto-pick so
  /// unrelated jam games aren't selected automatically.
  static bool isRelevantItchMatch(
    MetadataResult r, {
    required String query,
    String developer = '',
    Iterable<String> hintUrls = const [],
  }) {
    final wantedTitle = _loose(cleanItchTitle(query));
    final gotTitle = _loose(cleanItchTitle(r.title));
    if (wantedTitle.isEmpty || gotTitle.isEmpty) return false;

    // Exclude translations/mods/OSTs unless the query itself asked for them.
    if (_itchExtraWords.hasMatch(r.title) && !_itchExtraWords.hasMatch(query)) {
      return false;
    }

    final sub = _itchSubdomain(r.sourceUrl);
    final knownSubs = {
      for (final u in hintUrls)
        if (_itchSubdomain(u).isNotEmpty) _itchSubdomain(u),
    };
    final knownGameUrls = {
      for (final u in hintUrls)
        if (_itchSubdomain(u).isNotEmpty &&
            (Uri.tryParse(u)?.pathSegments.where((s) => s.isNotEmpty).isNotEmpty ?? false))
          u.trim().toLowerCase().replaceAll(RegExp(r'/+$'), ''),
    };
    final normUrl = r.sourceUrl.trim().toLowerCase().replaceAll(RegExp(r'/+$'), '');
    if (knownGameUrls.contains(normUrl)) return true;
    // Found on a creator page guessed from the developer's name: unverified.
    if (r.unverifiedCreator && !knownSubs.contains(sub)) return false;

    final fromKnownCreator = sub.isNotEmpty && knownSubs.contains(sub);
    final hasKnownDev = _looseDev(developer).isNotEmpty;
    final devMatches = hasKnownDev &&
        (sameDeveloper(r.developer, developer) ||
            (sub.isNotEmpty && sameDeveloper(sub, developer)));

    // If we know the game's developer (and this isn't from a hint URL), reject
    // candidates whose author is a different developer (e.g. a jam game that
    // happens to share the title).
    if (hasKnownDev && !fromKnownCreator && !devMatches && r.developer.trim().isNotEmpty) {
      return false;
    }

    if (gotTitle == wantedTitle) return true;
    if ((fromKnownCreator || devMatches) &&
        (gotTitle.startsWith(wantedTitle) || wantedTitle.startsWith(gotTitle))) {
      return true;
    }
    return false;
  }

  /// Candidate `https://<creator>.itch.io` root URLs and direct game URLs
  /// derived from [hintUrls] and [developer].
  static ({List<String> directGameUrls, List<String> creatorUrls, Set<String> guessedCreatorUrls})
      _itchDiscoveryTargets({
    String developer = '',
    Iterable<String> hintUrls = const [],
  }) {
    final direct = <String>[];
    final creators = <String>[];
    final seenDirect = <String>{};
    final seenCreators = <String>{};

    void addCreator(String sub) {
      final clean = sub.toLowerCase().replaceAll(RegExp(r'[^a-z0-9-]'), '');
      if (clean.length < 2 || clean == 'www') return;
      final url = 'https://$clean.itch.io';
      if (seenCreators.add(url)) creators.add(url);
    }

    for (final raw in hintUrls) {
      final sub = _itchSubdomain(raw);
      if (sub.isEmpty) continue;
      addCreator(sub);
      final uri = Uri.tryParse(raw.trim());
      final segs = uri?.pathSegments.where((s) => s.isNotEmpty).toList() ?? const [];
      if (segs.length == 1 &&
          !const {'devlog', 'comments', 'purchase', 'download'}.contains(segs.first.toLowerCase())) {
        final gameUrl = 'https://$sub.itch.io/${segs.first}';
        if (seenDirect.add(gameUrl.toLowerCase())) direct.add(gameUrl);
      }
    }

    // Guess addresses from the developer's name only when no creator link is
    // known; a known link is the developer's, a guess may be anyone's.
    final guessed = <String>{};
    final cleanDev = creators.isEmpty ? cleanDeveloperName(developer) : '';
    void guess(String slug) {
      final before = creators.length;
      addCreator(slug);
      if (creators.length > before) guessed.add(creators.last);
    }

    if (cleanDev.isNotEmpty) {
      final fullSlug = _loose(cleanDev);
      final coreSlug = _looseDev(cleanDev);
      final hyphenSlug = cleanDev
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
      if (fullSlug.length >= 3) guess(fullSlug);
      if (coreSlug.length >= 3 && coreSlug != fullSlug) guess(coreSlug);
      if (hyphenSlug.length >= 3 && hyphenSlug.contains('-')) guess(hyphenSlug);
    }

    return (directGameUrls: direct, creatorUrls: creators.take(4).toList(), guessedCreatorUrls: guessed);
  }

  static Future<String> _fetchItchHtmlFast(
    String url,
    ScrapingService? scrapingService, {
    bool useWebViewFallback = false,
  }) async {
    try {
      final resp = await http
          .get(Uri.parse(url), headers: _baseHeaders)
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200 && resp.body.isNotEmpty && !_isItchRateLimited(resp.body)) {
        return resp.body;
      }
    } catch (_) {}
    if (useWebViewFallback && scrapingService != null) {
      try {
        return await scrapingService.getString(url);
      } catch (_) {}
    }
    return '';
  }

  static bool _isItchRateLimited(String html) =>
      html.contains('<title>429 Too Many Requests</title>') ||
      html.contains('<h1>429 Too Many Requests</h1>');

  /// Discovers itch.io games directly from a creator's profile page or direct
  /// `*.itch.io` links (which still list NSFW titles that `itch.io/search`
  /// hides with `noindex`).
  ///
  /// When [alreadyProbed] is supplied, URLs already in the set are skipped and
  /// newly fetched URLs are recorded so repeated calls during a single search
  /// session don't re-hit the same creator pages.
  static Future<List<MetadataResult>> discoverItchFromCreator(
    String query,
    ScrapingService? scrapingService, {
    String developer = '',
    Iterable<String> hintUrls = const [],
    Set<String>? alreadyProbed,
  }) async {
    final targets = _itchDiscoveryTargets(developer: developer, hintUrls: hintUrls);
    final discovered = <MetadataResult>[];

    final directToProbe = [
      for (final u in targets.directGameUrls)
        if (alreadyProbed == null || alreadyProbed.add(u.toLowerCase())) u,
    ];
    if (directToProbe.isNotEmpty) {
      final directResults = await Future.wait(directToProbe.map((directUrl) async {
        final html = await _fetchItchHtmlFast(directUrl, scrapingService);
        if (html.isEmpty) return null;
        final seed = MetadataResult(
          provider: 'itchio',
          id: directUrl,
          title: query,
          developer: cleanDeveloperName(developer),
          sourceUrl: directUrl,
        );
        final parsed = parseItchGamePage(seed, html);
        return parsed.title.isNotEmpty ? parsed : null;
      }));
      discovered.addAll(directResults.whereType<MetadataResult>());
    }

    for (final creatorUrl in targets.creatorUrls) {
      if (alreadyProbed != null && !alreadyProbed.add(creatorUrl.toLowerCase())) {
        continue;
      }
      final html = await _fetchItchHtmlFast(creatorUrl, scrapingService);
      if (html.isEmpty || !html.contains('game_cell')) continue;
      final guessed = targets.guessedCreatorUrls.contains(creatorUrl);
      final cells = _parseItchSearchHtml(
        html,
        query,
        // A guessed page's owner isn't known to be the developer, so its
        // games aren't credited to them.
        defaultDeveloper: guessed ? '' : cleanDeveloperName(developer),
      );
      discovered.addAll(guessed ? cells.map((c) => c.asUnverifiedCreator()) : cells);
    }

    return rankItchResults(
      discovered,
      query: query,
      developer: developer,
      hintUrls: hintUrls,
    );
  }

  /// Search itch.io for games, combining creator-profile discovery (for
  /// de-indexed NSFW games) with `itch.io/search` and ranking relevant matches
  /// to the top.
  static Future<List<MetadataResult>> searchItchio(
    String query,
    ScrapingService scrapingService, {
    String developer = '',
    Iterable<String> hintUrls = const [],
    Set<String>? alreadyProbed,
  }) async {
    final fromCreatorFuture = discoverItchFromCreator(
      query,
      scrapingService,
      developer: developer,
      hintUrls: hintUrls,
      alreadyProbed: alreadyProbed,
    );

    final uri = Uri.https('itch.io', '/search', {
      'q': query,
      'type': 'games',
    });
    String searchHtml = '';
    try {
      searchHtml = await scrapingService.getString(uri.toString());
    } catch (e) {
      final fromCreator = await fromCreatorFuture;
      if (fromCreator.isNotEmpty) return fromCreator;
      rethrow;
    }

    final fromCreator = await fromCreatorFuture;
    if (_isItchRateLimited(searchHtml)) {
      if (fromCreator.isNotEmpty) return fromCreator;
      throw const ScrapingException('itch.io rate-limited the request — try again in a moment.');
    }
    if (searchHtml.isEmpty && fromCreator.isEmpty) {
      throw const ScrapingException('itch.io returned an empty page.');
    }

    final fromSearch = searchHtml.isEmpty ? const <MetadataResult>[] : _parseItchSearchHtml(searchHtml, query);
    return rankItchResults(
      [...fromCreator, ...fromSearch],
      query: query,
      developer: developer,
      hintUrls: hintUrls,
    ).take(15).toList();
  }

  static List<MetadataResult> _parseItchSearchHtml(
    String body,
    String query, {
    String defaultDeveloper = '',
  }) {
    final doc = html_parser.parse(body);
    final cells = doc.querySelectorAll('div.game_cell');
    if (cells.isEmpty) return [];

    // Creator profile pages sometimes omit `.game_author` on each card because
    // every game on the page belongs to that creator.
    var pageAuthor = defaultDeveloper;
    if (pageAuthor.isEmpty) {
      final headerTitle = doc.querySelector('h1.profile_header, .profile_banner h1')?.text ?? '';
      final cleanHeader = headerTitle.replaceAll(RegExp(r'\s*-\s*itch\.io.*$', caseSensitive: false), '').trim();
      if (cleanHeader.isNotEmpty) {
        pageAuthor = cleanHeader;
      }
    }

    return cells.map((el) {
      final titleEl = el.querySelector('a.title.game_link') ??
          el.querySelector('.game_cell_data .title');
      final rawTitle = titleEl?.text.trim() ?? '';
      final title = cleanItchTitle(rawTitle);
      final href =
          titleEl?.attributes['href'] ?? el.querySelector('a')?.attributes['href'] ?? '';
      final devEl = el.querySelector('div.game_author a') ?? el.querySelector('div.game_author');
      final developer = (devEl?.text.trim().isNotEmpty ?? false)
          ? devEl!.text.trim()
          : pageAuthor;
      final synopsis = el.querySelector('div.game_text')?.text.trim() ?? '';
      final imgEl = el.querySelector('img.thumb_img') ??
          el.querySelector('img.lazy_loaded') ??
          el.querySelector('img');
      final coverUrl = imgEl?.attributes['data-lazy_src'] ??
          imgEl?.attributes['src'] ??
          '';
      final url =
          href.startsWith('http') ? href : 'https://itch.io$href';
      final tagEls = el.querySelectorAll(
          '.game_genre a, .game_genre, .tag_cloud a, .tag_container a, '
          'a.tag, span.tag_label');
      final tags = <String>{
        for (final t in tagEls)
          if (t.text.trim().isNotEmpty &&
              t.text.trim().length < 40 &&
              !_xfMetaTags.contains(t.text.trim().toLowerCase()))
            t.text.trim(),
      }.take(10).toList();
      return MetadataResult(
        provider: 'itchio',
        id: href.isEmpty ? url : href,
        title: title.isEmpty ? query : title,
        developer: developer,
        synopsis: synopsis,
        coverUrl: coverUrl,
        sourceUrl: url,
        tags: tags,
      );
    }).where((r) => r.title.isNotEmpty && r.sourceUrl.isNotEmpty).toList();
  }

  /// Ranks and deduplicates itch.io candidates so exact title + developer
  /// matches and games from the creator's own profile appear first.
  static List<MetadataResult> rankItchResults(
    Iterable<MetadataResult> candidates, {
    required String query,
    String developer = '',
    Iterable<String> hintUrls = const [],
  }) {
    final wantedTitle = _loose(cleanItchTitle(query));
    final knownSubs = {
      for (final u in hintUrls)
        if (_itchSubdomain(u).isNotEmpty) _itchSubdomain(u),
    };
    final hasKnownDev = _looseDev(developer).isNotEmpty;

    final byUrl = <String, MetadataResult>{};
    for (final r in candidates) {
      final key = r.sourceUrl.trim().toLowerCase().replaceAll(RegExp(r'/+$'), '');
      if (key.isEmpty) continue;
      byUrl.putIfAbsent(key, () => r);
    }

    int score(MetadataResult r) {
      final gotTitle = _loose(cleanItchTitle(r.title));
      final sub = _itchSubdomain(r.sourceUrl);
      final fromKnownCreator = sub.isNotEmpty && knownSubs.contains(sub);
      final devMatches = hasKnownDev &&
          (sameDeveloper(r.developer, developer) ||
              (sub.isNotEmpty && sameDeveloper(sub, developer)));
      final isExtra = _itchExtraWords.hasMatch(r.title) && !_itchExtraWords.hasMatch(query);
      final relevant = isRelevantItchMatch(
        r,
        query: query,
        developer: developer,
        hintUrls: hintUrls,
      );

      var s = 0;
      if (relevant) s += 100;
      if (fromKnownCreator) s += 60;
      if (devMatches) s += 50;
      if (wantedTitle.isNotEmpty && gotTitle == wantedTitle) {
        s += 40;
      } else if (wantedTitle.isNotEmpty &&
          (gotTitle.startsWith(wantedTitle) || wantedTitle.startsWith(gotTitle))) {
        s += 20;
      } else if (wantedTitle.isNotEmpty && gotTitle.contains(wantedTitle)) {
        s += 10;
      }
      if (isExtra) s -= 45;
      if (hasKnownDev && !fromKnownCreator && !devMatches && r.developer.trim().isNotEmpty) {
        s -= 50;
      }
      return s;
    }

    final indexed = byUrl.values.toList().asMap().entries.toList();
    indexed.sort((a, b) {
      final cmp = score(b.value).compareTo(score(a.value));
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });
    return [for (final e in indexed) e.value];
  }

  /// Fetches and parses a picked itch.io game page (`https://<creator>.itch.io/<game>`)
  /// for high-res cover art, screenshots, synopsis, tags, rating, and links.
  static Future<MetadataResult> fetchItchDetails(
    MetadataResult result,
    ScrapingService scrapingService,
  ) async {
    if (result.sourceUrl.isEmpty) return result;
    try {
      final html = await _fetchItchHtmlFast(
        result.sourceUrl,
        scrapingService,
        useWebViewFallback: true,
      );
      if (html.isEmpty || _isItchRateLimited(html)) return result;
      return parseItchGamePage(result, html);
    } catch (e) {
      debugPrint('itch.io detail fetch failed: $e');
      return result;
    }
  }

  /// Parses an itch.io game page (`view_game`) into an enriched [MetadataResult].
  static MetadataResult parseItchGamePage(MetadataResult seed, String html) {
    final doc = html_parser.parse(html);

    // ── Title ─────────────────────────────────────────────────────────────
    final h1Title = doc.querySelector('h1.game_title')?.text.trim() ?? '';
    final metaTitle = doc.querySelector('meta[property="og:title"]')?.attributes['content'] ??
        doc.querySelector('meta[name="twitter:title"]')?.attributes['content'] ??
        '';
    final rawTitle = h1Title.isNotEmpty ? h1Title : metaTitle;
    final title = rawTitle.isNotEmpty ? cleanItchTitle(rawTitle) : seed.title;

    // ── Info panel rows (Author, Genre, Tags, Published, Links) ───────────
    var developer = seed.developer;
    var releaseDate = seed.releaseDate;
    final tags = <String>[...seed.tags];
    final infoLinks = <String>[];

    for (final tr in doc.querySelectorAll('.info_panel_wrapper tr, .game_info_panel_widget tr')) {
      final cells = tr.querySelectorAll('td');
      if (cells.length < 2) continue;
      final label = cells[0].text.trim().toLowerCase();
      final valCell = cells[1];

      if (label == 'author' || label == 'authors') {
        final authors = valCell
            .querySelectorAll('a')
            .map((a) => a.text.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        final authorText = authors.isNotEmpty ? authors.join(', ') : valCell.text.trim();
        if (authorText.isNotEmpty) developer = cleanDeveloperName(authorText);
      } else if (label == 'genre' || label == 'tags') {
        for (final a in valCell.querySelectorAll('a')) {
          final t = a.text.trim();
          if (t.isNotEmpty &&
              !_xfMetaTags.contains(t.toLowerCase()) &&
              !tags.any((existing) => existing.toLowerCase() == t.toLowerCase())) {
            tags.add(t);
          }
        }
      } else if (label == 'published' || label == 'release date') {
        final abbr = valCell.querySelector('abbr')?.attributes['title'] ?? '';
        final rawDate = abbr.isNotEmpty ? abbr.split('@').first.trim() : valCell.text.trim();
        if (rawDate.isNotEmpty) releaseDate = rawDate;
      }

      for (final a in valCell.querySelectorAll('a[href]')) {
        final href = (a.attributes['href'] ?? '').trim();
        if (href.isNotEmpty) infoLinks.add(href);
      }
    }

    if (developer.isEmpty) {
      final byMatch = RegExp(r'\s+by\s+(.+?)(?:\s*-\s*itch\.io)?$', caseSensitive: false)
          .firstMatch(metaTitle.isNotEmpty ? metaTitle : (doc.querySelector('title')?.text ?? ''));
      if (byMatch != null) {
        developer = cleanDeveloperName(byMatch.group(1) ?? '');
      } else {
        final mobileLabel = doc.querySelector('a.view_more .mobile_label')?.text.trim() ?? '';
        if (mobileLabel.isNotEmpty) developer = cleanDeveloperName(mobileLabel);
      }
    }

    // ── Cover & Screenshots ───────────────────────────────────────────────
    final ogImage = (doc.querySelector('meta[property="og:image"]')?.attributes['content'] ??
            doc.querySelector('meta[name="twitter:image"]')?.attributes['content'] ??
            '')
        .trim();
    final coverUrl = ogImage.isNotEmpty ? ogImage : seed.coverUrl;

    final screenshots = <String>[];
    final previews = <String, String>{...seed.previewUrls};
    for (final a in doc.querySelectorAll(
        '.screenshot_list a[data-image_lightbox], a[data-image_lightbox="true"], .screenshot_list a[href]')) {
      final full = (a.attributes['href'] ?? '').trim();
      if (full.isEmpty || !full.startsWith('http')) continue;
      if (!screenshots.contains(full)) screenshots.add(full);
      final img = a.querySelector('img');
      final thumb = (img?.attributes['data-lazy_src'] ?? img?.attributes['src'] ?? '').trim();
      if (thumb.isNotEmpty && thumb != full) {
        previews[full] = thumb;
      }
    }

    // ── Rating ────────────────────────────────────────────────────────────
    var rating = seed.rating;
    final ratingAttr = doc
        .querySelector('.aggregate_rating [itemprop="ratingValue"]')
        ?.attributes['content'];
    if (ratingAttr != null) {
      rating = double.tryParse(ratingAttr) ?? rating;
    } else {
      for (final script in doc.querySelectorAll('script[type="application/ld+json"]')) {
        final m = RegExp(r'"ratingValue"\s*:\s*"?([\d.]+)"?').firstMatch(script.text);
        if (m != null) {
          rating = double.tryParse(m.group(1)!) ?? rating;
          break;
        }
      }
    }

    // ── Synopsis & Support Links ──────────────────────────────────────────
    final descEl = doc.querySelector('div.formatted_description');
    final descLinks = <String>[
      if (descEl != null)
        for (final a in descEl.querySelectorAll('a[href]'))
          if ((a.attributes['href'] ?? '').trim().isNotEmpty) a.attributes['href']!.trim(),
    ];
    final synopsis = _extractItchSynopsis(descEl, doc, fallback: seed.synopsis);

    final sub = _itchSubdomain(seed.sourceUrl);
    // The info table and the creator's own page are the creator's; links in
    // the description may be anyone's (a collaborator, a translator).
    final creatorUrls = [
      ...infoLinks,
      if (sub.isNotEmpty) 'https://$sub.itch.io/',
      ...seed.supportLinks,
    ];
    final support = supportLinksFromUrls(creatorUrls).map((l) => l.url).toList();
    final found = foundLinksFrom([
      for (final u in creatorUrls) (url: u, where: LinkWhere.creatorRecord),
      for (final u in descLinks) (url: u, where: LinkWhere.elsewhere),
    ]);

    return MetadataResult(
      provider: seed.provider,
      id: seed.id,
      title: title,
      developer: developer,
      synopsis: synopsis,
      coverUrl: coverUrl,
      screenshotUrls: screenshots.take(screenshotLimit).toList(),
      sourceUrl: seed.sourceUrl,
      tags: tags.take(20).toList(),
      releaseDate: releaseDate,
      rating: rating,
      previewUrls: previews,
      supportLinks: support,
      foundLinks: found,
      unverifiedCreator: seed.unverifiedCreator,
    );
  }

  static final _itchPlotHeading = RegExp(
    r'^(?:plot|synopsis|story|overview|summary|description|about(?:\s+the\s+game)?)\s*:?$',
    caseSensitive: false,
  );
  static final _itchStopHeading = RegExp(
    r'^(?:about\s+(?:me|us|the\s+(?:author|dev|developer|creator))|features?|'
    r'characters?|links?|support|patreon|subscribestar|discord|changelog|'
    r'credits?|controls?|install(?:ation)?|how\s+to\s+install|downloads?|'
    r'system\s+requirements?|warnings?|content\s+warnings?)\s*:?$',
    caseSensitive: false,
  );

  static String _extractItchSynopsis(
    Element? descEl,
    Document doc, {
    required String fallback,
  }) {
    if (descEl != null) {
      final blocks = <({bool isHeading, String text})>[];
      for (final child in descEl.children) {
        final tag = child.localName ?? '';
        final copy = child.clone(true);
        for (final br in copy.querySelectorAll('br')) {
          br.replaceWith(Text('\n'));
        }
        final text = copy.text
            .split('\n')
            .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
            .where((l) => l.isNotEmpty && !RegExp(r'^[_=\-*~—–]{3,}$').hasMatch(l))
            .join('\n')
            .trim();
        if (text.isEmpty) continue;
        final isHeading = const {'h1', 'h2', 'h3', 'h4'}.contains(tag) ||
            (text.length < 40 && !text.contains('.'));
        blocks.add((isHeading: isHeading, text: text));
      }

      // Pass 1: if there is an explicit "Plot" / "Story" / "Synopsis" heading,
      // collect paragraphs after it until the next section heading.
      final plotIdx = blocks.indexWhere((b) => b.isHeading && _itchPlotHeading.hasMatch(b.text));
      if (plotIdx >= 0) {
        final picked = <String>[];
        for (var i = plotIdx + 1; i < blocks.length; i++) {
          if (blocks[i].isHeading && _itchStopHeading.hasMatch(blocks[i].text)) break;
          if (blocks[i].isHeading && blocks[i].text.length < 30 && picked.isNotEmpty) break;
          picked.add(blocks[i].text);
        }
        if (picked.isNotEmpty) return picked.join('\n\n').trim();
      }

      // Pass 2: collect general narrative paragraphs, skipping link-only banners.
      final paragraphs = <String>[];
      for (final b in blocks) {
        if (b.isHeading && _itchStopHeading.hasMatch(b.text)) {
          if (paragraphs.isNotEmpty) break;
          continue;
        }
        if (b.isHeading && b.text.length < 35) continue;
        if (RegExp(r'^(?:patreon|subscribestar|discord|itch\.io|\s*[|•-]\s*)+$', caseSensitive: false)
            .hasMatch(b.text)) {
          continue;
        }
        paragraphs.add(b.text);
        if (paragraphs.join('\n\n').length >= 900) break;
      }
      if (paragraphs.isNotEmpty) return paragraphs.join('\n\n').trim();
    }

    final metaDesc = (doc.querySelector('meta[property="og:description"]')?.attributes['content'] ??
            doc.querySelector('meta[name="description"]')?.attributes['content'] ??
            '')
        .trim();
    return metaDesc.isNotEmpty ? metaDesc : fallback;
  }

  /// XenForo thread-prefix labels that appear at the START of thread titles,
  /// either as span elements (stripped by the DOM pass) or as plain text
  /// (stripped by the iterative pass in [_cleanXenforoTitle]).
  /// Order matters for multi-word prefixes — list longer ones first.
  static const _xfTitlePrefixes = <String>[
    'rpg maker', 'unreal engine', 'wolf rpg', 'on hold', 'tyranobuilder',
    "ren'py", 'renpy', 'rpgm', 'unity', 'html', 'unreal', 'flash',
    'godot', 'java', 'twine', 'construct', 'webgl', '3dcg', '2dcg',
    'vn', 'ai', 'completed', 'abandoned', 'onhold', 'paused', 'demo',
  ];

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

  // ── Thread Detail Enrichment (F95Zone / LewdCorner) ───────────────────────

  /// Fetch the actual game thread page and extract cover image + screenshots.
  static Future<MetadataResult> fetchThreadDetails(
    MetadataResult result,
    ScrapingService scrapingService,
  ) async {
    if (result.sourceUrl.isEmpty) return result;
    try {
      final html = await scrapingService.getString(result.sourceUrl);
      if (html.isEmpty) return result;
      final parsed = _parseThreadPage(result, html);
      if (parsed.provider == 'lewdcorner') await _addGuestPreviews(parsed);
      if (parsed.sourceUrl.contains('f95zone.to')) return _withF95Rating(parsed);
      return parsed;
    } catch (e) {
      debugPrint('Thread detail fetch failed: $e');
      return result;
    }
  }

  /// A thread as the game page shows it: what Fetch Metadata would read, plus
  /// its download links and changelog.
  static Future<(MetadataResult, ThreadDownloads)?> fetchThread(
    String url,
    ScrapingService scrapingService,
  ) async {
    final html = await scrapingService.getString(url);
    if (html.isEmpty) return null;
    final provider = url.contains('f95zone') ? 'f95zone' : url.contains('azkosel') ? 'azc' : 'lewdcorner';
    final empty = MetadataResult(provider: provider, id: url, title: '', developer: '', sourceUrl: url);
    return (_parseThreadPage(empty, html), ThreadParser.parse(html, url));
  }

  /// F95Zone's thread pages don't show a rating, but its title search does.
  static Future<MetadataResult> _withF95Rating(MetadataResult r) async {
    final id = UpdateCheckService.threadId(r.sourceUrl);
    final queries = UpdateCheckService.searchQueries(r.title);
    if (id == null || queries.isEmpty) return r;
    try {
      for (final row in await UpdateCheckService.searchF95(queries.first)) {
        if (row.id == id && row.rating > 0) return r._copy(rating: row.rating);
      }
    } catch (e) {
      debugPrint('F95Zone rating lookup failed: $e');
    }
    return r;
  }

  /// Logged in, LewdCorner embeds some images (usually the cover) at full size
  /// with no thumbnail in the page. The logged-out page still links one, so
  /// fill [r]'s missing previews from there.
  static Future<void> _addGuestPreviews(MetadataResult r) async {
    final needsThumbnail = [r.coverUrl, ...r.screenshotUrls]
        .any((url) => isLoginOnlyImage(url) && !r.previewUrls.containsKey(url));
    if (!needsThumbnail) return;
    try {
      final resp = await http
          .get(Uri.parse(r.sourceUrl), headers: _baseHeaders)
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        guestPreviews(resp.body).forEach((url, thumb) => r.previewUrls.putIfAbsent(url, () => thumb));
      }
    } catch (e) {
      debugPrint('Logged-out thread fetch failed (${r.sourceUrl}): $e');
    }
  }

  static MetadataResult _parseThreadPage(MetadataResult result, String body) {
    final doc = html_parser.parse(body);

    // The first post in the thread contains the game description + images.
    // Strategy: grab the FIRST post (Azkosel's Corner renders it as an
    // article.message--article), then the div.bbWrapper inside its
    // message-body, where XenForo 2.x renders bbCode content. Not just the
    // first bbWrapper: the LewdCorner and Azkosel's Corner themes render
    // custom thread fields (developer links, other games…) as bbWrappers
    // above the body.
    final opArticle =
        doc.querySelector('article.message--post, article.message--article') ??
            doc.querySelector('article.message');
    final opEl = opArticle?.querySelector('.message-body .bbWrapper') ??
        opArticle?.querySelector('div.bbWrapper') ??
        opArticle?.querySelector('.message-body') ??
        doc.querySelector('div.bbWrapper');
    if (opEl == null) return result;
    final fields = _customFields(opArticle);

    // ── Extract full-size images from the OP post ────────────────────────
    //
    // XenForo 2 uses thumbnails in <img src> and puts the full-res URL in:
    //   1. div.bbImageWrapper[data-lb-src] or [data-src] — native lightbox src
    //   2. a[href] wrapping the <img>        — lightbox anchor href
    //   3. img[data-url]                     — sometimes used for full-res
    //
    // For externally-hosted images (imgbox, postimages, etc.) the <img src>
    // IS the full-res URL because they have no wrapper lightbox mechanism.
    //
    // Strategy: prefer wrapper/anchor full-res first; fall back to img src
    // only for images that aren't wrapped in a lightbox container.

    final siteBase = switch (result.provider) {
      'f95zone'    => 'https://f95zone.to',
      'azc'        => 'https://azkoselscorner.com',
      _            => 'https://lewdcorner.com',
    };

    String absUrl(String url) {
      if (url.startsWith('//')) return 'https:$url';
      if (!url.startsWith('http')) return '$siteBase$url';
      return url;
    }

    final imageUrls = <String>[];
    final previews = <String, String>{};

    // Pass 1 — XenForo lightbox wrappers: div.bbImageWrapper. The full-res
    //   URL is in data-lb-src on older installs and data-src on current ones
    //   (all three forums as of 2026-10); fall back to the wrapped <img>.
    for (final wrapper in opEl.querySelectorAll('div.bbImageWrapper')) {
      final img = wrapper.querySelector('img');
      final raw = (wrapper.attributes['data-lb-src'] ??
              wrapper.attributes['data-src'] ??
              img?.attributes['data-url'] ??
              img?.attributes['src'] ??
              '')
          .trim();
      if (raw.isEmpty || raw.startsWith('data:')) continue;
      final src = absUrl(raw);
      if (!imageUrls.contains(src)) imageUrls.add(src);
    }

    // Pass 1b — LewdCorner / some XenForo installs use [data-lb-src] on <a>
    //   instead of on a div wrapper.  Also catch class="js-lbImage".
    for (final a in opEl.querySelectorAll(
        'a[data-lb-src], a.js-lbImage, a[data-fancybox]')) {
      final src = absUrl(
        (a.attributes['data-lb-src'] ??
                a.attributes['data-fancybox-src'] ??
                a.attributes['href'] ??
                '')
            .trim(),
      );
      if (src.isEmpty) { continue; }
      if (!RegExp(r'\.(jpe?g|png|webp|gif|avif)(\?|$)', caseSensitive: false)
          .hasMatch(src)) { continue; }
      if (!imageUrls.contains(src)) { imageUrls.add(src); }
    }

    // Pass 2 — lightbox anchors: <a href="…"> wrapping an <img>
    //   Covers both XenForo native attachments and externally-linked images
    //   where the poster linked to the full image.
    for (final a in opEl.querySelectorAll('a[href]')) {
      final href = (a.attributes['href'] ?? '').trim();
      // Only follow anchors that point directly to an image file, or to a
      // XenForo attachment (/attachments/title-png.864396/ serves the full
      // image; LewdCorner wraps its thumbnails in these).
      final isAttachment = isLoginOnlyImage(href);
      if (!RegExp(r'\.(jpe?g|png|webp|gif|avif)(\?|$)', caseSensitive: false)
              .hasMatch(href) &&
          !isAttachment) { continue; }
      // Must contain at least one <img> child (confirm it's an image link)
      final img = a.querySelector('img');
      if (img == null) { continue; }
      final src = absUrl(href);
      if (!imageUrls.contains(src)) imageUrls.add(src);
      // Attachment pages need a login; the thumbnail inside (its largest
      // srcset entry, else src) doesn't, so the fetch modal previews that.
      if (isAttachment) {
        final srcset = (img.attributes['srcset'] ?? '').trim();
        final thumb = srcset.isNotEmpty
            ? srcset.split(',').last.trim().split(RegExp(r'\s+')).first
            : (img.attributes['src'] ?? '').trim();
        if (thumb.isNotEmpty && !thumb.startsWith('data:')) {
          previews[src] = absUrl(thumb);
        }
      }
    }

    // Pass 3 — fallback for imgs NOT inside a bbImageWrapper or lightbox <a>
    //   These are usually externally-hosted images already at full resolution.
    for (final img in opEl.querySelectorAll('img')) {
      // Skip if already captured via a wrapper/anchor in passes 1–2
      final parentA = img.parent;
      final inLightboxAnchor = parentA?.localName == 'a' &&
          (parentA?.attributes['href'] ?? '').isNotEmpty;
      final inWrapper = img.parent?.classes.contains('bbImageWrapper') == true ||
          img.parent?.parent?.classes.contains('bbImageWrapper') == true;
      if (inLightboxAnchor || inWrapper) continue;

      // Skip tiny images (emoji, avatars, icons)
      final w = int.tryParse(img.attributes['width'] ?? '0') ?? 0;
      final h = int.tryParse(img.attributes['height'] ?? '0') ?? 0;
      if ((w > 0 && w < 100) || (h > 0 && h < 100)) continue;

      var src = (img.attributes['data-url'] ??
              img.attributes['data-src'] ??
              img.attributes['data-lazy-src'] ??
              img.attributes['src'] ?? '')
          .trim();
      if (src.isEmpty || src.startsWith('data:')) continue;

      // Skip obvious thumbnails by URL pattern (thumb_, _thumb., /thumb/)
      if (RegExp(r'(^|[/_-])thumb[_./]', caseSensitive: false).hasMatch(src)) continue;

      src = absUrl(src);
      if (!imageUrls.contains(src)) imageUrls.add(src);
    }

    // ── Extract developer and synopsis from labeled fields in OP text ────────
    //
    // XenForo game threads follow a structured template with bold labels:
    //   <b>Developer:</b> SomeDev<br>
    //   <b>Overview:</b><br>Synopsis text...<br>
    //
    // When we call opEl.text we get the plain-text version with labels intact.
    // Regex on that text is more reliable than DOM walking because thread
    // authors don't always use the same HTML structure. <br> becomes a line
    // break first — some posts have no newline after it, which hid the next
    // "Label:" from the synopsis pattern. A <br> followed by a source newline
    // still counts once. Zero-width spaces are dropped.
    final textCopy = opEl.clone(true);
    for (final br in textCopy.querySelectorAll('br')) {
      br.replaceWith(Text('\u0000'));
    }
    final opText = textCopy.text
        .replaceAll(RegExp('\u0000[ \t]*\n?'), '\n')
        .replaceAll('​', '');

    // The last bracket of a game thread's title is its developer:
    // "Guilty Pleasure [v0.65] [Quonix]".
    final titleEl = doc.querySelector('h1.p-title-value');
    final rawTitle = titleEl == null ? '' : _threadTitleText(titleEl);
    final titleDeveloper =
        RegExp(r'\[([^\[\]]+)\]\s*$').firstMatch(rawTitle)?.group(1)?.trim() ?? '';

    // Developer: the theme's custom thread field when there is one
    // (LewdCorner "Developer Name", Azkosel's Corner "Developer/Studio"),
    // else a "Developer:" label anywhere in the OP text.
    String developer = result.developer;
    if (developer.isEmpty) {
      developer = fields['developer name'] ??
          fields['developer/studio'] ??
          fields['developer'] ??
          '';
    }
    if (developer.isEmpty) {
      final devMatch = RegExp(
        r'^Developer(?:\s*/\s*Publisher)?[ \t]*:[ \t]*(.+)$',
        multiLine: true,
        caseSensitive: false,
      ).firstMatch(opText);
      if (devMatch != null) {
        // F95Zone runs the developer's links straight into the name
        // ("Quonix Patreon - Discord"). If the line starts with the title's
        // developer, the rest is links, whatever they're called.
        final line = devMatch.group(1) ?? '';
        final startsWithTitle = titleDeveloper.isNotEmpty &&
            '${line.toLowerCase()} '.startsWith('${titleDeveloper.toLowerCase()} ');
        developer = startsWithTitle ? titleDeveloper : line;
      }
    }
    // Fallback: the title's developer is a weak signal, so only use it if the
    // OP text gave us nothing.
    developer = cleanDeveloperName(developer);
    if (developer.isEmpty) developer = cleanDeveloperName(titleDeveloper);

    // Synopsis: look for "Overview:" or "Synopsis:" labeled section.
    // Capture everything after the label until the next "Label:" header
    // (possibly indented, e.g. "Spoiler: Genre:" inside a spoiler block, or
    // ": Genre:" where the theme draws "Spoiler" as an icon), a XenForo
    // BBCode tag line, or end-of-string.  Trim whitespace and drop
    // "View attachment …" placeholder lines.
    // End-of-string is (?![\s\S]): Dart has no \Z — it matches a literal "Z"
    // (any "z" here, case-insensitively), which cut "Frozen Past" to "Fro".
    String synopsis = result.synopsis;
    if (synopsis.isEmpty) {
      final synopsisMatch = RegExp(
        r'(?:Overview|Synopsis)[:\s]*\n?([\s\S]+?)(?=\n[ \t]*:?[ \t]*[A-Z][^\n:]{0,30}:|\n\[|(?![\s\S]))',
        multiLine: true,
        caseSensitive: false,
      ).firstMatch(opText);
      if (synopsisMatch != null) {
        synopsis = (synopsisMatch.group(1) ?? '')
            .replaceAll(RegExp(r'^[ \t]*View attachment[^\n]*$', multiLine: true), '')
            .trim()
            .replaceAll(RegExp(r'\n{3,}'), '\n\n');
        // Cap to 1 200 chars so the UI doesn't overflow
        if (synopsis.length > 1200) synopsis = synopsis.substring(0, 1200).trimRight();
      }
    }

    final cover = imageUrls.isNotEmpty ? imageUrls.first : result.coverUrl;
    final screenshots = imageUrls.length > 1
        ? imageUrls.sublist(1).take(screenshotLimit).toList()
        : result.screenshotUrls;

    // ── Re-extract clean title from H1 ───────────────────────────────────
    // The thread page H1 (<h1 class="p-title-value">) renders prefix labels
    // as <span> elements, so stripping spans (and theme icons) + applying
    // _cleanXenforoTitle gives the correct game title even when search
    // results include prefixes as plain text.
    String title = result.title;
    final h1El = doc.querySelector('h1.p-title-value');
    if (h1El != null) {
      final h1Title = _cleanXenforoTitle(_threadTitleText(h1El));
      if (h1Title.isNotEmpty) title = h1Title;
    }

    // ── Extract XenForo tag list ──────────────────────────────────────────
    // XenForo 2.x renders tags in a <ul class="js-tagList"> or <div class="tagList">
    // Each tag is an <a class="tagItem"> element.
    final tagEls = doc.querySelectorAll(
        '.js-tagList a.tagItem, '
        '.tagList a.tagItem, '
        '.js-tagList .tagItem, '
        '.tagList a, '
        'ul.listPlain--tagList a');
    final tags = tagEls
        .map((el) => el.text.trim())
        .where((t) =>
            t.isNotEmpty &&
            t.length < 60 &&
            !_xfMetaTags.contains(t.toLowerCase()))
        .toSet()
        .take(25)
        .toList();

    // ── Extract creator-support & other-game links ───────────────────────
    // Custom thread fields ("Developer Links" on LewdCorner / AzC) and the
    // "Developer:" line come first, skipping "Other Games" / "Extras" /
    // "Patches" so another game's or modder's link isn't mistaken for the
    // developer's. "Other Games" fields and lines are collected separately.
    final foundLinks = _extractSupportUrls(opArticle, opEl);
    final supportLinks = supportLinksFromUrls([
      for (final l in foundLinks)
        if (l.where.trusted) l.url,
    ]).map((l) => l.url).toList();
    final otherGames = _extractOtherGames(
      opArticle,
      opEl,
      absUrl: absUrl,
      excludeTitle: title,
    );
    final version = _extractThreadVersion(fields, opText, rawTitle);

    return MetadataResult(
      provider: result.provider,
      id: result.id,
      title: title,
      developer: developer,
      synopsis: synopsis,
      coverUrl: cover,
      screenshotUrls: screenshots,
      sourceUrl: result.sourceUrl,
      tags: tags.isNotEmpty ? tags : result.tags,
      releaseDate: result.releaseDate.isNotEmpty
          ? result.releaseDate
          : (fields['release date'] ?? ''),
      previewUrls: previews,
      imagesLocked: (opArticle ?? opEl).querySelector('.messageHide--attach') != null,
      supportLinks: supportLinks.isNotEmpty ? supportLinks : result.supportLinks,
      foundLinks: foundLinks.isNotEmpty ? foundLinks : result.foundLinks,
      otherGames: otherGames.isNotEmpty ? otherGames : result.otherGames,
      version: version.isNotEmpty ? version : result.version,
    );
  }

  /// Custom thread fields some themes show above the first post
  /// (dl.pairs--customField: <dt> label, <dd> value), keyed by lowercased label.
  static Map<String, String> _customFields(Element? post) {
    final fields = <String, String>{};
    if (post == null) return fields;
    for (final pair in post.querySelectorAll('dl.pairs--customField')) {
      final label = (pair.querySelector('dt')?.text ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .replaceAll(RegExp(r':\s*$'), '')
          .trim()
          .toLowerCase();
      final value =
          (pair.querySelector('dd')?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (label.isNotEmpty && value.isNotEmpty) fields[label] = value;
    }
    return fields;
  }

  static final _ignoredLinkLine = RegExp(
    r'^(?:other\s+games?|extras?|patch(?:es)?|mods?|walkthroughs?|translations?)\s*:',
    caseSensitive: false,
  );
  static final _developerLinkLine = RegExp(
    r'^(?:developer|creator|author|studio|publisher|support|links?|patreon|subscribestar|website)\b',
    caseSensitive: false,
  );
  static final _plainUrlRe = RegExp(r'https?://[^\s"<>]+', caseSensitive: false);

  static final _otherGamesLine = RegExp(
    r'^other\s+(?:games?|projects?|titles?|works?)\s*:',
    caseSensitive: false,
  );

  static String _extractThreadVersion(
    Map<String, String> fields,
    String opText,
    String rawTitle,
  ) {
    final fromField = (fields['version'] ?? '').trim();
    if (fromField.isNotEmpty) return fromField;
    final opMatch = RegExp(
      r'^Version[ \t]*:[ \t]*(.+)$',
      multiLine: true,
      caseSensitive: false,
    ).firstMatch(opText);
    if (opMatch != null) {
      final v = (opMatch.group(1) ?? '').trim();
      if (v.isNotEmpty) return v;
    }
    final titleMatch = RegExp(
      r'\[(v[\d.]+[^\]]*|\d+(?:\.\d+)+[^\]]*|(?:ch(?:apter)?|ep(?:isode)?|part|season)\.?\s*\d+[^\]]*)\]',
      caseSensitive: false,
    ).firstMatch(rawTitle);
    return titleMatch?.group(1)?.trim() ?? '';
  }

  static List<OtherGameLink> _extractOtherGames(
    Element? opArticle,
    Element opEl, {
    required String Function(String) absUrl,
    required String excludeTitle,
  }) {
    final raw = <OtherGameLink>[];

    if (opArticle != null) {
      for (final pair in opArticle.querySelectorAll('dl.pairs--customField')) {
        final label = (pair.querySelector('dt')?.text ?? '').toLowerCase();
        if (!label.contains('other game') && !label.contains('other project')) continue;
        for (final a in pair.querySelectorAll('a[href]')) {
          final href = (a.attributes['href'] ?? '').trim();
          if (href.isNotEmpty) raw.add((title: a.text.trim(), url: absUrl(href)));
        }
      }
    }

    var lineText = '';
    var lineLinks = <OtherGameLink>[];

    void flushLine() {
      final trimmed = lineText.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (lineLinks.isNotEmpty && _otherGamesLine.hasMatch(trimmed)) {
        raw.addAll(lineLinks);
      }
      lineText = '';
      lineLinks = <OtherGameLink>[];
    }

    void walk(Node node) {
      if (node is Text) {
        lineText = '$lineText${node.text}';
        return;
      }
      if (node is Element) {
        final tag = node.localName;
        if (tag == 'br' || tag == 'div' || tag == 'p' || tag == 'li' || tag == 'tr') {
          flushLine();
        }
        if (tag == 'a') {
          final href = (node.attributes['href'] ?? '').trim();
          if (href.isNotEmpty) {
            lineLinks.add((title: node.text.trim(), url: absUrl(href)));
          }
        }
        node.nodes.forEach(walk);
        if (tag == 'div' || tag == 'p' || tag == 'li' || tag == 'tr') {
          flushLine();
        }
      }
    }

    walk(opEl);
    flushLine();

    return otherGameLinksFrom(raw, excludeTitle: excludeTitle);
  }

  /// Every creator link in a thread's opening post, with where it was found:
  /// a developer custom field, the "Developer:" line, or anywhere else (where
  /// a modder's, an uploader's or a translator's links also sit). Lines about
  /// other games, extras or patches are skipped.
  static List<FoundLink> _extractSupportUrls(Element? opArticle, Element opEl) {
    final found = <FoundLink>[];

    if (opArticle != null) {
      for (final pair in opArticle.querySelectorAll('dl.pairs--customField')) {
        final label = (pair.querySelector('dt')?.text ?? '').toLowerCase();
        if (label.contains('other game')) continue;
        final urls = <String>[
          for (final a in pair.querySelectorAll('a[href]')) a.attributes['href'] ?? '',
          for (final m in _plainUrlRe.allMatches(pair.text)) m.group(0) ?? '',
        ];
        final isDevField = label.contains('developer') ||
            label.contains('support') ||
            label.contains('link') ||
            label.contains('creator');
        for (final u in urls) {
          found.add((url: u, where: isDevField ? LinkWhere.developerLinks : LinkWhere.elsewhere));
        }
      }
    }

    var lineText = '';
    var lineUrls = <String>[];

    void flushLine() {
      final trimmed = lineText.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (lineUrls.isNotEmpty && !_ignoredLinkLine.hasMatch(trimmed)) {
        final where = _developerLinkLine.hasMatch(trimmed) ? LinkWhere.developerLine : LinkWhere.elsewhere;
        for (final u in lineUrls) {
          found.add((url: u, where: where));
        }
      }
      lineText = '';
      lineUrls = <String>[];
    }

    void walk(Node node) {
      if (node is Text) {
        lineText = '$lineText${node.text}';
        for (final m in _plainUrlRe.allMatches(node.text)) {
          lineUrls.add(m.group(0) ?? '');
        }
        return;
      }
      if (node is Element) {
        final tag = node.localName;
        if (tag == 'br' || tag == 'div' || tag == 'p' || tag == 'li' || tag == 'tr') {
          flushLine();
        }
        if (tag == 'a') {
          final href = (node.attributes['href'] ?? '').trim();
          if (href.isNotEmpty) lineUrls.add(href);
        }
        node.nodes.forEach(walk);
        if (tag == 'div' || tag == 'p' || tag == 'li' || tag == 'tr') {
          flushLine();
        }
      }
    }

    walk(opEl);
    flushLine();

    return foundLinksFrom(found);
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
