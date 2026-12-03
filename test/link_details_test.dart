// #50: reading a pasted link and the page behind it.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/services/link_details.dart';

void main() {
  test('kinds of link', () {
    expect(readPastedLink('https://f95zone.to/threads/my-game-v0-5-dev.12345/')!.kind, LinkKind.thread);
    expect(readPastedLink('https://f95zone.to/threads/my-game-v0-5-dev.12345/')!.source, 'f95zone');
    expect(readPastedLink('lewdcorner.com/threads/x.99/')!.source, 'lewdcorner');
    expect(readPastedLink('https://mega.nz/file/abc#key')!.kind, LinkKind.host);
    expect(readPastedLink('https://pixeldrain.com/u/xyz')!.kind, LinkKind.host);
    expect(readPastedLink('https://example.com/files/Game-0.5-pc.zip?dl=1')!.kind, LinkKind.file);
    expect(readPastedLink('https://dev.example.com/my-game')!.kind, LinkKind.page);
    expect(readPastedLink('not a link'), isNull);
    expect(readPastedLink(''), isNull);
    expect(readPastedLink('ftp://x.com/a'), isNull);
  });

  test('a title from a thread address', () {
    expect(titleFromThreadUrl('https://f95zone.to/threads/my-cool-game-v0-5-dev.12345/'), 'My Cool Game');
    expect(titleFromThreadUrl('https://f95zone.to/threads/12345/'), 'Game');
  });

  test('file name gives title and version', () {
    final f = detailsFromFileName('Wrong-Way-Home-0.5.2-pc.zip');
    expect(f.firstWhere((x) => x.field == FoundField.version).value, '0.5.2');
    expect(f.firstWhere((x) => x.field == FoundField.title).value.toLowerCase(), contains('wrong way home'));
    expect(f.every((x) => x.from == FoundFrom.fileName), isTrue);
  });

  test('page data first, then title, file name and labelled text', () {
    const html = '''
<html><head>
<title>Night Shift v0.3 by Moonlit - itch.io</title>
<meta property="og:title" content="Night Shift">
<meta property="og:image" content="/img/cover.png">
<meta property="og:description" content="A story about nights.">
<script type="application/ld+json">{"@context":"https://schema.org","@type":"VideoGame","name":"Night Shift","author":{"@type":"Person","name":"Moonlit Games"},"softwareVersion":"0.3"}</script>
</head><body>
<h1>Night Shift</h1>
<p>Developer: Moonlit Games</p>
<p>Version: 0.3</p>
<div class="file">NightShift-0.3-pc.zip 512 MB</div>
</body></html>''';
    final found = detailsFromPage(html, 'https://moonlit.example.com/night-shift');
    final best = bestOf(found);
    expect(best[FoundField.title]!.value, 'Night Shift');
    expect(best[FoundField.title]!.from, FoundFrom.pageData);
    expect(best[FoundField.developer]!.value, 'Moonlit Games');
    expect(best[FoundField.version]!.value, '0.3');
    expect(best[FoundField.cover]!.value, 'https://moonlit.example.com/img/cover.png');
    expect(best[FoundField.synopsis]!.value, 'A story about nights.');
    expect(found.any((f) => f.from == FoundFrom.fileName && f.field == FoundField.version), isTrue);
    expect(found.any((f) => f.from == FoundFrom.pageText && f.field == FoundField.developer), isTrue);
    // The title tag loses the site name it ends with.
    expect(found.where((f) => f.from == FoundFrom.pageTitle).map((f) => f.value), contains('Night Shift v0.3 by Moonlit'));
    final choices = choicesOf(found)[FoundField.title]!;
    expect(choices.first.value, 'Night Shift');
    expect(choices.where((c) => c.value == 'Night Shift').length, 1, reason: 'no repeats');
  });

  test('a bare host page still gives the file name', () {
    const html = '<html><head><title>Download file</title></head><body><span>Game_Name-1.2.rar</span></body></html>';
    final best = bestOf(detailsFromPage(html, 'https://host.example/abc'));
    expect(best[FoundField.version]!.value, '1.2');
    expect(best[FoundField.version]!.from, FoundFrom.fileName);
  });

  test('broken JSON-LD is ignored', () {
    const html = '<html><head><script type="application/ld+json">{oops</script><meta property="og:title" content="X"></head></html>';
    expect(bestOf(detailsFromPage(html, 'https://a.example/'))[FoundField.title]!.value, 'X');
  });
}
