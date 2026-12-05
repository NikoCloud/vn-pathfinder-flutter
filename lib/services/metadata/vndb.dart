part of '../metadata_service.dart';

/// Searching VNDB (its public API, no sign-in).
abstract final class VndbSource {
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
          headers: {...MetadataService._baseHeaders, 'Content-Type': 'application/json'},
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
        .take(MetadataService.screenshotLimit)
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
}
