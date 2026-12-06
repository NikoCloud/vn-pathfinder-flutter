// Local fetch bench: runs Local fetch over a library folder outside the app,
// so a change to how names, versions and covers are read can be tried in
// seconds without building the app.
//
// It reads only the games' own files. It never opens the app's data, a
// game's .vnpf folder or anything fetched before, and it writes nothing into
// the library.
//
//   dart run tool/local_fetch_bench.dart <library folder> [options]
//
//   --out <folder>       where the report goes (default dist/local-fetch-bench)
//   --jobs <n>           games read at once (default 4)
//   --only <text>        only folders whose path contains this
//   --compare <file>     an earlier run's .json: the report marks what changed
//   --limit <seconds>    give up on a game after this long (default 5; 0 = never)
//   --list               list the games found, fetch nothing
//
// Writes report.html (open in a browser), and run-<time>.json plus
// latest.json to compare later runs against.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/folder_names.dart';
import 'package:vn_pathfinder/services/game_detect.dart';
import 'package:vn_pathfinder/services/renpy_local.dart';

Future<void> main(List<String> args) async {
  String? library, out, only, compare;
  var jobs = 4;
  var listOnly = false;
  var limit = 5.0;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    String next() => i + 1 < args.length ? args[++i] : (throw ArgumentError('$a needs a value'));
    switch (a) {
      case '--out':
        out = next();
      case '--jobs':
        jobs = int.parse(next());
      case '--only':
        only = next().toLowerCase();
      case '--compare':
        compare = next();
      case '--limit':
        limit = double.parse(next());
      case '--list':
        listOnly = true;
      default:
        library = a;
    }
  }
  if (library == null || !Directory(library).existsSync()) {
    stderr.writeln('Usage: dart run tool/local_fetch_bench.dart <library folder> [--list] [--only text] [--jobs n] [--compare run.json]');
    exit(64);
  }
  out ??= p.join('dist', 'local-fetch-bench');

  final clock = Stopwatch()..start();
  final found = searchLibrary(Directory(library)).games;
  final searchMs = clock.elapsedMilliseconds;
  final games = [
    for (final (dir, engine) in found)
      if (only == null || dir.path.toLowerCase().contains(only)) (dir.path, engine.name),
  ];
  stdout.writeln('${games.length} game folders in $searchMs ms '
      '(${games.where((g) => g.$2 == 'renpy').length} Ren\'Py)');

  if (listOnly) {
    for (final (path, engine) in games) {
      final (key, version, display) = _folderParse(path);
      stdout.writeln('${engine.padRight(7)} ${p.relative(path, from: library)}  ->  $display | ${version.isEmpty ? '-' : version}  [$key]');
    }
    return;
  }

  // Ren'Py games are fetched; the others are listed with their folder name.
  final results = List<Map<String, dynamic>?>.filled(games.length, null);
  var next = 0, done = 0;
  final fetchClock = Stopwatch()..start();
  Future<void> worker() async {
    while (next < games.length) {
      final i = next++;
      final (path, engine) = games[i];
      results[i] = engine == 'renpy' ? await Isolate.run(() => _fetchOne(path, limit)) : _folderOnly(path, engine);
      done++;
      stdout.write('\r$done/${games.length}  ${fetchClock.elapsed.inSeconds} s   ');
    }
  }

  await Future.wait([for (var j = 0; j < jobs; j++) worker()]);
  stdout.writeln();
  final rows = [for (final r in results) r!..['folder'] = p.relative(r['path'] as String, from: library)];

  Map<String, Map<String, dynamic>> before = {};
  if (compare != null) {
    final old = jsonDecode(File(compare).readAsStringSync()) as Map<String, dynamic>;
    before = {for (final r in old['games'] as List) (r as Map)['folder'] as String: Map<String, dynamic>.from(r)};
  }

  final run = {
    'library': library,
    'when': DateTime.now().toIso8601String(),
    'search_ms': searchMs,
    'fetch_ms': fetchClock.elapsedMilliseconds,
    'jobs': jobs,
    'games': rows,
  };
  final dir = Directory(out)..createSync(recursive: true);
  final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-').substring(0, 19);
  final json = const JsonEncoder.withIndent(' ').convert(run);
  File(p.join(dir.path, 'run-$stamp.json')).writeAsStringSync(json);
  File(p.join(dir.path, 'latest.json')).writeAsStringSync(json);
  File(p.join(dir.path, 'report.html')).writeAsStringSync(_html(run, before));

  final renpy = rows.where((r) => r['engine'] == 'renpy').toList();
  int count(bool Function(Map<String, dynamic>) t) => renpy.where(t).length;
  stdout.writeln('Ren\'Py: ${renpy.length} · title ${count((r) => r['title'] != null)} · '
      'version ${count((r) => r['version'] != null)} · cover ${count((r) => r['cover_bytes'] != null)} · '
      'cleaned ${count((r) => r['raw_title'] != r['title'])} · errors ${count((r) => r['error'] != null)}');
  stdout.writeln('Fetch: ${(fetchClock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s with $jobs at once');
  stdout.writeln('Report: ${p.absolute(dir.path, 'report.html')}');
}

/// The folder name read the way the app reads it, with a folder named only
/// by its version taking its title from the folder above.
(String, String, String) _folderParse(String path) {
  final name = p.basename(path);
  return parseFolderName(isVersionOnlyName(name) ? '${p.basename(p.dirname(path))}-$name' : name);
}

Map<String, dynamic> _folderOnly(String path, String engine) {
  final (key, version, display) = _folderParse(path);
  return {'path': path, 'engine': engine, 'key': key, 'folder_title': display, 'folder_version': version};
}

Map<String, dynamic> _fetchOne(String path, double limitSeconds) {
  final limit = limitSeconds > 0 ? Duration(milliseconds: (limitSeconds * 1000).round()) : null;
  final row = _folderOnly(path, 'renpy');
  final clock = Stopwatch()..start();
  try {
    final info = localFetch(Directory(path), timeLimit: limit);
    if (info.timedOut) row['timed_out'] = true;
    row
      ..['raw_title'] = info.rawTitle
      ..['title'] = info.title
      ..['title_changes'] = info.titleChanges
      ..['other_names'] = info.otherNames
      ..['version'] = info.version
      ..['cover_bytes'] = info.cover?.length
      ..['cover_ext'] = info.cover == null ? null : info.coverExt
      ..['icon'] = info.icon != null
      ..['ms'] = clock.elapsedMilliseconds;
    // A short form for a name (AOSM): look for the full one, timed apart.
    final raw = info.rawTitle;
    if (raw != null && looksAbbreviated(raw)) {
      final t = Stopwatch()..start();
      final left = limit == null ? null : limit - clock.elapsed;
      final g = left != null && left <= Duration.zero
          ? null
          : expandAbbreviation(Directory(path), raw,
              knownNames: [row['folder_title'] as String, ...info.otherNames], timeLimit: left);
      row
        ..['abbr_ms'] = t.elapsedMilliseconds
        ..['full_name'] = g?.name
        ..['full_name_how'] = g == null
            ? 'nothing found'
            : '${g.confidence}, ${g.source}${g.count > 0 ? ', ${g.count}x' : ''}${g.filesRead > 0 ? ', ${g.filesRead} files' : ''}';
    }
  } catch (e) {
    row['error'] = '$e';
  }
  row['ms'] ??= clock.elapsedMilliseconds;
  return row;
}

String _squash(String? s) => (s ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

String _esc(Object? v) => const HtmlEscape().convert(v == null ? '' : '$v');

String _html(Map<String, dynamic> run, Map<String, Map<String, dynamic>> before) {
  final rows = (run['games'] as List).cast<Map<String, dynamic>>();
  final renpy = rows.where((r) => r['engine'] == 'renpy').toList();
  int count(bool Function(Map<String, dynamic>) t) => renpy.where(t).length;
  final times = [for (final r in renpy) r['ms'] as int]..sort();
  int pct(double q) => times.isEmpty ? 0 : times[((times.length - 1) * q).round()];

  // Flags worth a look: the name read from the files doesn't match the folder.
  List<String> flags(Map<String, dynamic> r) => [
        if (r['error'] != null) 'error',
        if (r['timed_out'] == true) 'timed out',
        if (r['engine'] == 'renpy' && r['title'] == null) 'no title',
        if (r['raw_title'] != null && r['raw_title'] != r['title']) 'cleaned',
        if (r['title'] != null && _squash(r['title']) != _squash(r['folder_title']) &&
            !_squash(r['title']).contains(_squash(r['folder_title'])) &&
            !_squash(r['folder_title']).contains(_squash(r['title'])))
          'differs from folder',
        if (r['version'] != null && (r['folder_version'] as String).isNotEmpty &&
            _squash(r['version']).replaceFirst('v', '') != _squash(r['folder_version']).replaceFirst('v', ''))
          'version differs',
        if (before.isNotEmpty && _changed(r, before[r['folder']])) 'changed',
      ];

  final b = StringBuffer()
    ..writeln('<!DOCTYPE html><html><head><meta charset="utf-8"><title>Local fetch bench</title><style>')
    ..writeln('body{font:13px system-ui,sans-serif;margin:16px;background:#14161a;color:#ddd}'
        'table{border-collapse:collapse;width:100%}th,td{padding:4px 6px;border-bottom:1px solid #2a2d33;text-align:left;vertical-align:top}'
        'th{position:sticky;top:0;background:#1d2026;cursor:pointer}tr:hover td{background:#1b1e24}'
        '.f{display:inline-block;padding:0 5px;margin:1px;border-radius:3px;background:#333;font-size:11px}'
        '.f-error,.f-no,.f-timed{background:#6b2b2b}.f-cleaned{background:#2b4a6b}.f-differs,.f-version{background:#6b5a2b}.f-changed{background:#2b6b3d}'
        '.dim{color:#777}.old{color:#c88;text-decoration:line-through}.num{text-align:right}'
        '#bar{margin:10px 0}input{background:#1d2026;color:#ddd;border:1px solid #333;padding:4px 8px;width:260px}')
    ..writeln('</style></head><body>')
    ..writeln('<h2>Local fetch bench</h2>')
    ..writeln('<p>${_esc(run['when'])} · ${rows.length} game folders, ${renpy.length} Ren\'Py · '
        'search ${run['search_ms']} ms · fetch ${((run['fetch_ms'] as int) / 1000).toStringAsFixed(1)} s with ${run['jobs']} at once · '
        'per game median ${pct(.5)} ms, 90% ${pct(.9)} ms, slowest ${pct(1)} ms</p>')
    ..writeln('<p>Ren\'Py: title ${count((r) => r['title'] != null)} · version ${count((r) => r['version'] != null)} · '
        'cover ${count((r) => r['cover_bytes'] != null)} · other names ${count((r) => (r['other_names'] as List?)?.isNotEmpty == true)} · cleaned ${count((r) => r['raw_title'] != r['title'])} · '
        'differs from folder ${renpy.where((r) => flags(r).contains('differs from folder')).length} · '
        'errors ${count((r) => r['error'] != null)}'
        '${before.isEmpty ? '' : ' · changed since last run ${rows.where((r) => _changed(r, before[r['folder']])).length}'}</p>')
    ..writeln('<div id="bar"><input id="q" placeholder="Filter (text or a flag)" oninput="filt()"> '
        '<label><input type="checkbox" id="fl" onchange="filt()" style="width:auto"> flagged only</label></div>')
    ..writeln('<table id="t"><thead><tr><th>Folder</th><th>Folder title</th><th>Folder ver</th>'
        '<th>Raw name (files)</th><th>Cleaned name</th><th>Other names (files)</th><th>Full name of a short form</th><th>Version (files)</th><th>Cover</th><th class="num">ms</th><th>Flags</th></tr></thead><tbody>');
  for (final r in rows) {
    final f = flags(r);
    final old = before[r['folder']];
    String cell(String k) {
      final now = _esc(r[k]);
      if (old != null && '${old[k]}' != '${r[k]}' && old.containsKey(k)) {
        return '<span class="old">${_esc(old[k])}</span> $now';
      }
      return now;
    }

    b.writeln('<tr data-flag="${f.isNotEmpty ? 1 : 0}">'
        '<td>${_esc(r['folder'])}${r['engine'] == 'renpy' ? '' : ' <span class="dim">(${_esc(r['engine'])})</span>'}</td>'
        '<td>${_esc(r['folder_title'])}</td><td>${_esc(r['folder_version'])}</td>'
        '<td>${cell('raw_title')}</td><td>${cell('title')}${((r['title_changes'] as List?) ?? const []).isEmpty ? '' : '<div class="dim">${_esc((r['title_changes'] as List).join('; '))}</div>'}</td>'
        '<td>${_esc(((r['other_names'] as List?) ?? const []).join(' · '))}</td>'
        '<td>${cell('full_name')}${r['full_name_how'] == null ? '' : ' <span class="dim">(${_esc(r['full_name_how'])}, ${r['abbr_ms']} ms)</span>'}</td>'
        '<td>${cell('version')}</td>'
        '<td>${r['cover_bytes'] == null ? '' : '${((r['cover_bytes'] as int) / 1024).round()} KB ${_esc(r['cover_ext'])}'}</td>'
        '<td class="num">${r['ms'] ?? ''}</td>'
        '<td>${f.map((x) => '<span class="f f-${x.split(' ').first}">$x</span>').join()}${r['error'] == null ? '' : '<div class="dim">${_esc(r['error'])}</div>'}</td></tr>');
  }
  b
    ..writeln('</tbody></table><script>')
    ..writeln('function filt(){const q=document.getElementById("q").value.toLowerCase(),fl=document.getElementById("fl").checked;'
        'for(const tr of document.querySelectorAll("#t tbody tr")){tr.style.display=(!q||tr.textContent.toLowerCase().includes(q))&&(!fl||tr.dataset.flag==="1")?"":"none"}}')
    ..writeln('document.querySelectorAll("th").forEach((th,i)=>th.onclick=()=>{const tb=document.querySelector("#t tbody"),rs=[...tb.rows],'
        'd=th.dataset.d=th.dataset.d==="1"?"-1":"1";rs.sort((a,b)=>{const x=a.cells[i].textContent,y=b.cells[i].textContent,'
        'nx=parseFloat(x),ny=parseFloat(y);return (isNaN(nx)||isNaN(ny)?x.localeCompare(y):nx-ny)*d});rs.forEach(r=>tb.appendChild(r))});')
    ..writeln('</script></body></html>');
  return b.toString();
}

bool _changed(Map<String, dynamic> r, Map<String, dynamic>? old) =>
    old != null && const ['raw_title', 'title', 'version', 'cover_bytes', 'full_name'].any((k) => '${old[k]}' != '${r[k]}');
