import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import 'scanner_service.dart' show parseFolderName;
import 'thread_parser.dart';

/// Reading a pasted link (#50): what kind it is, and what a page says about
/// the game behind it.

/// What a pasted link points at.
enum LinkKind {
  /// A thread on a site the app reads (F95Zone, LewdCorner, Azkosel's
  /// Corner): the Get sheet takes it from there.
  thread,

  /// A file host the app knows (Mega, Pixeldrain and the rest).
  host,

  /// The address of an archive itself.
  file,

  /// Any other page.
  page,
}

class PastedLink {
  final String url;
  final LinkKind kind;

  /// For a thread, the site: 'f95zone', 'lewdcorner' or 'azc'.
  final String source;
  const PastedLink(this.url, this.kind, {this.source = ''});
}

/// Reads a pasted link, or null when it isn't a web address.
PastedLink? readPastedLink(String text) {
  var raw = text.trim();
  if (raw.isEmpty || raw.contains(' ')) return null;
  if (!raw.contains('://')) raw = 'https://$raw';
  final uri = Uri.tryParse(raw);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || !uri.host.contains('.')) return null;
  final host = uri.host.toLowerCase();
  final url = uri.toString();
  bool on(String domain) => host == domain || host.endsWith('.$domain');
  if (uri.path.contains('/threads/')) {
    if (on('f95zone.to')) return PastedLink(url, LinkKind.thread, source: 'f95zone');
    if (on('lewdcorner.com')) return PastedLink(url, LinkKind.thread, source: 'lewdcorner');
    if (on('azkoselscorner.com')) return PastedLink(url, LinkKind.thread, source: 'azc');
  }
  if (isArchiveName(uri.pathSegments.isEmpty ? '' : uri.pathSegments.last)) return PastedLink(url, LinkKind.file);
  if (ThreadParser.isFileHost(url)) return PastedLink(url, LinkKind.host);
  return PastedLink(url, LinkKind.page);
}

bool isArchiveName(String name) => const {'.zip', '.rar', '.7z'}.contains(p.extension(name).toLowerCase());

/// A title guessed from a thread address: `/threads/my-game-v0-5-dev.12345/`
/// gives "My Game". The Get sheet reads the real one from the thread.
String titleFromThreadUrl(String url) {
  final m = RegExp(r'/threads/([^/?#]+?)(?:\.\d+)?/?(?:[?#]|$)').firstMatch(url);
  if (m == null) return 'Game';
  final words = Uri.decodeComponent(m.group(1)!).split(RegExp(r'[-_]+')).where((w) => w.isNotEmpty).toList();
  // Drop the version and developer parts the sites add to the slug.
  final cut = words.indexWhere((w) => RegExp(r'^(v\d.*|\d+)$', caseSensitive: false).hasMatch(w));
  if (cut == 0) return 'Game';
  final title = (cut > 0 ? words.take(cut) : words).map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
  return title.isEmpty ? 'Game' : title;
}

/// Where a value was found, best first.
enum FoundFrom {
  pageData('page data'),
  pageTitle('page title'),
  fileName('file name'),
  pageText('page text');

  final String label;
  const FoundFrom(this.label);
}

/// What a link's details are made of.
enum FoundField { title, version, developer, cover, synopsis }

class Found {
  final FoundField field;
  final String value;
  final FoundFrom from;
  const Found(this.field, this.value, this.from);

  @override
  bool operator ==(Object other) => other is Found && other.field == field && other.value == value && other.from == from;
  @override
  int get hashCode => Object.hash(field, value, from);
  @override
  String toString() => '$field "$value" (${from.label})';
}

/// Title and version from a file or folder name (`Game-0.5-pc.zip`).
List<Found> detailsFromFileName(String name) {
  if (name.isEmpty) return const [];
  final stem = isArchiveName(name) ? p.basenameWithoutExtension(name) : name;
  final (_, version, display) = parseFolderName(stem);
  return [
    if (display.trim().isNotEmpty) Found(FoundField.title, display.trim(), FoundFrom.fileName),
    if (version.isNotEmpty) Found(FoundField.version, version, FoundFrom.fileName),
  ];
}

/// Everything a page says about the game, best sources first: the data a
/// page publishes for link previews and search engines (Open Graph,
/// schema.org JSON-LD), its title and first heading, a file name in the
/// address or on the page, and labelled lines in its text ("Developer:").
/// Each value says where it came from, so a guess shows as a guess. Values
/// repeat when several sources agree; [bestOf] picks.
List<Found> detailsFromPage(String html, String url) {
  final doc = html_parser.parse(html);
  final out = <Found>[];
  void add(FoundField f, String? value, FoundFrom from) {
    final v = _clean(value);
    if (v.isEmpty) return;
    if (f == FoundField.cover) {
      final abs = Uri.tryParse(url)?.resolve(v).toString() ?? v;
      if (!abs.startsWith('http')) return;
      out.add(Found(f, abs, from));
      return;
    }
    out.add(Found(f, f == FoundField.title ? _stripSiteName(v) : v, from));
  }

  // schema.org JSON-LD: a game or software entry, often with all of it.
  for (final s in doc.querySelectorAll('script[type="application/ld+json"]')) {
    for (final entry in _jsonLdEntries(s.text)) {
      final type = '${entry['@type']}'.toLowerCase();
      if (!RegExp(r'game|software|product|creativework|book').hasMatch(type)) continue;
      add(FoundField.title, _str(entry['name']), FoundFrom.pageData);
      add(FoundField.version, _str(entry['softwareVersion'] ?? entry['version']), FoundFrom.pageData);
      add(FoundField.developer, _name(entry['author'] ?? entry['creator'] ?? entry['publisher'] ?? entry['brand']), FoundFrom.pageData);
      add(FoundField.cover, _image(entry['image']), FoundFrom.pageData);
      add(FoundField.synopsis, _str(entry['description']), FoundFrom.pageData);
    }
  }

  // Open Graph and the like.
  String? meta(String key) =>
      doc.querySelector('meta[property="$key"]')?.attributes['content'] ?? doc.querySelector('meta[name="$key"]')?.attributes['content'];
  add(FoundField.title, meta('og:title') ?? meta('twitter:title'), FoundFrom.pageData);
  add(FoundField.cover, meta('og:image') ?? meta('twitter:image'), FoundFrom.pageData);
  add(FoundField.synopsis, meta('og:description') ?? meta('description'), FoundFrom.pageData);
  add(FoundField.developer, meta('author'), FoundFrom.pageData);

  // The page's own title and first heading.
  add(FoundField.title, doc.querySelector('h1')?.text, FoundFrom.pageTitle);
  add(FoundField.title, doc.querySelector('title')?.text, FoundFrom.pageTitle);

  // A file name: in the address, or shown on a host's page.
  final last = Uri.tryParse(url)?.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
  final names = <String>{
    if (isArchiveName(last)) Uri.decodeComponent(last),
    for (final m in RegExp(r'[\w.\-\[\]() ]+\.(?:zip|rar|7z)\b', caseSensitive: false).allMatches(_text(doc)))
      m.group(0)!.trim(),
  };
  for (final n in names.take(3)) {
    out.addAll(detailsFromFileName(n));
  }

  // Labelled lines in the text, as forum posts write them.
  final text = _text(doc);
  for (final (field, labels) in const [
    (FoundField.developer, r'developer|dev|author|made by|creator|publisher'),
    (FoundField.version, r'version|current version'),
  ]) {
    final m = RegExp('(?:^|\\n)\\s*(?:$labels)\\s*[:：]\\s*([^\\n]{1,80})', caseSensitive: false).firstMatch(text);
    add(field, m?.group(1), FoundFrom.pageText);
  }
  return out;
}

/// The value to use for each field: the first found, in source order.
Map<FoundField, Found> bestOf(List<Found> found) {
  final out = <FoundField, Found>{};
  for (final f in found) {
    out.putIfAbsent(f.field, () => f);
  }
  return out;
}

/// Each field's different values, best first, without repeats.
Map<FoundField, List<Found>> choicesOf(List<Found> found) {
  final out = <FoundField, List<Found>>{};
  for (final f in found) {
    final list = out.putIfAbsent(f.field, () => []);
    if (!list.any((e) => e.value.toLowerCase() == f.value.toLowerCase())) list.add(f);
  }
  return out;
}

String _text(Document doc) {
  final body = doc.body;
  if (body == null) return '';
  for (final e in body.querySelectorAll('script, style, noscript')) {
    e.remove();
  }
  // Block elements end lines, so "Developer: X" stays on its own line.
  for (final e in body.querySelectorAll('br, p, div, li, tr, h1, h2, h3, h4, dt, dd')) {
    e.append(Text('\n'));
  }
  return body.text.replaceAll(RegExp(r'[ \t ]+'), ' ');
}

String _clean(String? s) => (s ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// "My Game by Dev - itch.io" → "My Game by Dev": site names that pages put
/// after their titles.
String _stripSiteName(String title) =>
    title.replaceFirst(RegExp(r'\s+[-|–—·]\s+[^-|–—·]{2,40}$'), '').replaceFirst(RegExp(r'^Download\s+', caseSensitive: false), '');

Iterable<Map<String, dynamic>> _jsonLdEntries(String text) sync* {
  Object? data;
  try {
    data = jsonDecode(text);
  } catch (_) {
    return;
  }
  Iterable<Object?> walk(Object? d) sync* {
    if (d is List) {
      for (final e in d) {
        yield* walk(e);
      }
    } else if (d is Map) {
      yield d;
      if (d['@graph'] != null) yield* walk(d['@graph']);
    }
  }

  for (final e in walk(data)) {
    if (e is Map<String, dynamic>) yield e;
  }
}

String? _str(Object? v) => v is String ? v : v is num ? '$v' : null;
String? _name(Object? v) => v is String ? v : v is Map ? _str(v['name']) : v is List && v.isNotEmpty ? _name(v.first) : null;
String? _image(Object? v) => v is String ? v : v is Map ? _str(v['url'] ?? v['contentUrl']) : v is List && v.isNotEmpty ? _image(v.first) : null;
