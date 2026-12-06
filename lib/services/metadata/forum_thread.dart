part of '../metadata_service.dart';

/// Reading a forum game thread (F95Zone, LewdCorner, Azkosel's Corner): its
/// details, version, links and pictures.
abstract final class ForumThread {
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
      if (parsed.sourceUrl.contains('f95zone.to')) return _withF95Rating(parsed, scrapingService);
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
  static Future<MetadataResult> _withF95Rating(MetadataResult r, ScrapingService scraping) async {
    final id = UpdateCheckService.threadId(r.sourceUrl);
    final queries = UpdateCheckService.searchQueries(r.title);
    if (id == null || queries.isEmpty) return r;
    try {
      for (final row in await UpdateCheckService.searchF95(queries.first, scraping)) {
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
        .any((url) => MetadataService.isLoginOnlyImage(url) && !r.previewUrls.containsKey(url));
    if (!needsThumbnail) return;
    try {
      final resp = await http
          .get(Uri.parse(r.sourceUrl), headers: MetadataService._baseHeaders)
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        MetadataService.guestPreviews(resp.body).forEach((url, thumb) => r.previewUrls.putIfAbsent(url, () => thumb));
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
      final isAttachment = MetadataService.isLoginOnlyImage(href);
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
    final rawTitle = titleEl == null ? '' : ForumSearch._threadTitleText(titleEl);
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
        ? imageUrls.sublist(1).take(MetadataService.screenshotLimit).toList()
        : result.screenshotUrls;

    // ── Re-extract clean title from H1 ───────────────────────────────────
    // The thread page H1 (<h1 class="p-title-value">) renders prefix labels
    // as <span> elements, so stripping spans (and theme icons) + applying
    // ForumSearch._cleanXenforoTitle gives the correct game title even when search
    // results include prefixes as plain text.
    String title = result.title;
    final h1El = doc.querySelector('h1.p-title-value');
    if (h1El != null) {
      final h1Title = ForumSearch._cleanXenforoTitle(ForumSearch._threadTitleText(h1El));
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
            !MetadataService._xfMetaTags.contains(t.toLowerCase()))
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
}
