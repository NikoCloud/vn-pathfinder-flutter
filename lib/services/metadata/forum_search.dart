part of '../metadata_service.dart';

/// Searching the XenForo forums (F95Zone, LewdCorner, Azkosel's Corner) for
/// games, through the signed-in browser.
abstract final class ForumSearch {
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
    final wanted = MetadataService._loose(query);
    results = [
      ...results.where((r) => MetadataService._loose(r.title) == wanted),
      ...results.where((r) => MetadataService._loose(r.title) != wanted),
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

}
