// A game's data in layers: what you set by hand, what an online fetch found,
// and what Local fetch read from the game's files, each kept apart in the
// game's .vnpf folder:
//
//   .vnpf/layers/manual/metadata.json
//   .vnpf/layers/online/metadata.json   cover.*
//   .vnpf/layers/local/metadata.json    cover.*  icon.png
//
// What the app shows is built from them: each field from the first layer, in
// the order picked in the Library's View menu, that has it. That result is
// written where the app (and older versions of it) has always read a game's
// data, .vnpf/metadata.json and .vnpf/cover.*, so nothing that reads it
// changes. Turning a layer off shows the game without it, which is how a
// fetch's work is checked; turning it back on puts it back.
//
// Screenshots aren't layered: they come only from online fetches and stay
// where they are.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// The layers, as they're named on disk.
const layerManual = 'manual', layerOnline = 'online', layerLocal = 'local';
const allLayers = [layerManual, layerOnline, layerLocal];

/// Values that are settings, not data about the game: always taken from the
/// layers that have them, whatever is turned off, so turning a layer off
/// never stops a game from launching or its update alerts.
const alwaysShownKeys = {
  'launch_arguments',
  'exe_override',
  'source_url',
  'f95_url',
  'lc_url',
  'azc_url',
  'vndb_url',
  'itch_url',
};

/// Which layers are shown, and which wins when two have the same field.
class LayerView {
  /// Highest priority first.
  final List<String> order;
  final Set<String> off;
  const LayerView({this.order = allLayers, this.off = const {}});

  static const normal = LayerView();

  /// The view the app is showing. Set by the settings; jobs that run in the
  /// background are handed it.
  static LayerView current = normal;

  List<String> get shown => [for (final l in order) if (!off.contains(l)) l];
  bool get isNormal => _listEq(order, allLayers) && off.isEmpty;
  int rank(String layer) => order.indexOf(layer);

  Map<String, dynamic> toJson() => {'order': order, 'off': off.toList()};
  factory LayerView.fromJson(Object? j) {
    if (j is! Map) return normal;
    final order = [for (final l in j['order'] as List? ?? const []) if (allLayers.contains(l)) '$l'];
    for (final l in allLayers) {
      if (!order.contains(l)) order.add(l);
    }
    return LayerView(order: order, off: {for (final l in j['off'] as List? ?? const []) if (allLayers.contains(l)) '$l'});
  }

  @override
  bool operator ==(Object other) => other is LayerView && _listEq(order, other.order) && off.length == other.off.length && off.containsAll(other.off);
  @override
  int get hashCode => Object.hash(order.join(','), (off.toList()..sort()).join(','));
}

bool _listEq(List<String> a, List<String> b) => a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

const _vnpf = '.vnpf';
const _meta = 'metadata.json';
const _marker = '.layers-v1';

/// Where the merged result says its cover came from ('online', 'local',
/// 'manual'), for the custom art a person picked, which lives in the app's
/// own data: it counts only when manual edits are shown and rank above that.
const coverFromKey = '_cover_from';
const _coverSrcKey = '_cover_src';
const _coverLayerKey = '_cover_layer';

/// [meta] without the notes the shown file keeps about where its cover came
/// from, for a writer that started from the shown file.
Map<String, dynamic> withoutShownNotes(Map<String, dynamic> meta) =>
    Map.of(meta)..remove(coverFromKey)..remove(_coverSrcKey)..remove(_coverLayerKey);

Directory vnpfOf(Directory game) => Directory(p.join(game.path, _vnpf));
Directory layerDir(Directory game, String layer) => Directory(p.join(game.path, _vnpf, 'layers', layer));

Map<String, dynamic> _readJson(File f) {
  if (!f.existsSync()) return {};
  try {
    final j = jsonDecode(f.readAsStringSync());
    return j is Map ? Map<String, dynamic>.from(j) : {};
  } catch (_) {
    return {};
  }
}

void _writeJson(File f, Map<String, dynamic> m) {
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(m));
}

File? _coverIn(Directory dir) {
  if (!dir.existsSync()) return null;
  for (final f in dir.listSync().whereType<File>()) {
    final n = p.basename(f.path).toLowerCase();
    if (n.startsWith('cover.') && !n.contains('_new')) return f;
  }
  return null;
}

String _fingerprint(File f) {
  final s = f.statSync();
  return '${s.size}:${s.modified.millisecondsSinceEpoch}';
}

bool hasLayers(Directory game) => File(p.join(game.path, _vnpf, 'layers', _marker)).existsSync();

/// The layer existing data goes into: data from an online fetch (it saved
/// the game's page) to online, data only Local fetch wrote to local, and
/// anything else to manual: it can only be a hand edit or from an older
/// version of the app.
String layerForOldData(Map<String, dynamic> meta) {
  if ('${meta['source_url'] ?? ''}'.trim().isNotEmpty) return layerOnline;
  if (meta.containsKey('local_fetched')) return layerLocal;
  return layerManual;
}

/// Sorts a game's existing data into layers, once. The shown files are left
/// as they are; the cover is copied, never moved, so nothing is lost if this
/// stops halfway. Nothing happens to a game without data.
void ensureLayers(Directory game) {
  if (hasLayers(game)) return;
  final vnpf = vnpfOf(game);
  if (!vnpf.existsSync()) return;
  final meta = _readJson(File(p.join(vnpf.path, _meta)))
    ..remove(coverFromKey)
    ..remove(_coverSrcKey);
  final layer = layerForOldData(meta);
  final settings = {for (final k in ['launch_arguments', 'exe_override']) if (meta.containsKey(k)) k: meta.remove(k)};
  if (meta.isNotEmpty) _writeJson(File(p.join(layerDir(game, layer).path, _meta)), meta);
  if (settings.isNotEmpty) {
    final manual = File(p.join(layerDir(game, layerManual).path, _meta));
    _writeJson(manual, {..._readJson(manual), ...settings});
  }
  final cover = _coverIn(vnpf);
  if (cover != null) {
    final to = layerDir(game, layer)..createSync(recursive: true);
    cover.copySync(p.join(to.path, p.basename(cover.path).toLowerCase()));
  }
  final icon = File(p.join(vnpf.path, 'icon.png'));
  if (icon.existsSync()) {
    final to = layerDir(game, layer)..createSync(recursive: true);
    icon.copySync(p.join(to.path, 'icon.png'));
  }
  Directory(p.join(vnpf.path, 'layers')).createSync(recursive: true);
  File(p.join(vnpf.path, 'layers', _marker)).writeAsStringSync('${DateTime.now().toIso8601String()} from $layer\n');
}

/// One layer's data.
Map<String, dynamic> loadLayer(Directory game, String layer) {
  ensureLayers(game);
  return _readJson(File(p.join(layerDir(game, layer).path, _meta)));
}

/// Saves one layer's data and rebuilds what's shown.
void saveLayer(Directory game, String layer, Map<String, dynamic> meta, {LayerView? view}) {
  ensureLayers(game);
  _writeJson(File(p.join(layerDir(game, layer).path, _meta)), Map.of(meta)..remove(coverFromKey)..remove(_coverSrcKey));
  if (!hasLayers(game)) {
    File(p.join(vnpfOf(game).path, 'layers', _marker)).writeAsStringSync('${DateTime.now().toIso8601String()} new\n');
  }
  showLayers(game, view ?? LayerView.current);
}

/// Puts [bytes] in as [layer]'s cover (null removes it), and rebuilds what's
/// shown.
void setLayerCover(Directory game, String layer, List<int>? bytes, {String ext = '.png', LayerView? view}) {
  ensureLayers(game);
  final dir = layerDir(game, layer)..createSync(recursive: true);
  _coverIn(dir)?.deleteSync();
  if (bytes != null) File(p.join(dir.path, 'cover${ext.toLowerCase()}')).writeAsBytesSync(bytes);
  if (!hasLayers(game)) File(p.join(vnpfOf(game).path, 'layers', _marker)).writeAsStringSync('new\n');
  showLayers(game, view ?? LayerView.current);
}

/// After something wrote a new cover straight into .vnpf (an online fetch's
/// image download), moves it into [layer] and rebuilds what's shown. A cover
/// that's still the one shown before is left alone.
void claimShownCover(Directory game, String layer, {LayerView? view}) {
  ensureLayers(game);
  final vnpf = vnpfOf(game);
  final cover = _coverIn(vnpf);
  final before = _readJson(File(p.join(vnpf.path, _meta)))[_coverSrcKey];
  if (cover != null && _fingerprint(cover) != before) {
    final dir = layerDir(game, layer)..createSync(recursive: true);
    _coverIn(dir)?.deleteSync();
    cover.copySync(p.join(dir.path, p.basename(cover.path).toLowerCase()));
  }
  showLayers(game, view ?? LayerView.current);
}

/// Each field from the first shown layer that has it; settings from any.
Map<String, dynamic> mergeLayers(Map<String, Map<String, dynamic>> layers, LayerView view) {
  final out = <String, dynamic>{};
  bool has(Object? v) => v != null && !(v is String && v.trim().isEmpty) && !(v is List && v.isEmpty);
  for (final l in view.order) {
    final m = layers[l] ?? const {};
    final shown = !view.off.contains(l);
    for (final e in m.entries) {
      if (out.containsKey(e.key) || !has(e.value)) continue;
      if (shown || alwaysShownKeys.contains(e.key)) out[e.key] = e.value;
    }
  }
  return out;
}

/// Rebuilds the shown .vnpf/metadata.json, cover and icon from the layers in
/// [view]. A game not sorted into layers yet is left as it is.
void showLayers(Directory game, LayerView view) {
  if (!hasLayers(game)) return;
  final vnpf = vnpfOf(game);
  final layers = {for (final l in allLayers) l: _readJson(File(p.join(layerDir(game, l).path, _meta)))};
  final merged = mergeLayers(layers, view);

  // The cover: the first shown layer's.
  String? from;
  File? source;
  for (final l in view.shown) {
    final c = _coverIn(layerDir(game, l));
    if (c != null) {
      from = l;
      source = c;
      break;
    }
  }
  final shownCover = _coverIn(vnpf);
  final old = _readJson(File(p.join(vnpf.path, _meta)));
  final want = source == null ? null : '$from:${_fingerprint(source)}';
  if (want != old['_cover_layer'] || (source == null) != (shownCover == null)) {
    shownCover?.deleteSync();
    if (source != null) source.copySync(p.join(vnpf.path, p.basename(source.path)));
  }
  final now = _coverIn(vnpf);
  if (from != null) merged[coverFromKey] = from;
  if (now != null) merged[_coverSrcKey] = _fingerprint(now);
  if (want != null) merged['_cover_layer'] = want;

  // The icon: the first shown layer's.
  final icon = File(p.join(vnpf.path, 'icon.png'));
  File? iconSource;
  for (final l in view.shown) {
    final f = File(p.join(layerDir(game, l).path, 'icon.png'));
    if (f.existsSync()) {
      iconSource = f;
      break;
    }
  }
  if (iconSource == null) {
    if (icon.existsSync()) icon.deleteSync();
  } else if (!icon.existsSync() || icon.lengthSync() != iconSource.lengthSync()) {
    iconSource.copySync(icon.path);
  }

  final text = const JsonEncoder.withIndent('  ').convert(merged);
  final file = File(p.join(vnpf.path, _meta));
  if (!file.existsSync() || file.readAsStringSync() != text) file.writeAsStringSync(text);
}

/// Sorts and shows every game folder in [folders] for [view], for the View
/// menu. Returns how many games have data.
int showAll(Iterable<String> folders, LayerView view, {void Function(int done)? onProgress}) {
  var n = 0, done = 0;
  for (final f in folders) {
    final game = Directory(f);
    try {
      if (vnpfOf(game).existsSync()) {
        ensureLayers(game);
        showLayers(game, view);
        n++;
      }
    } catch (_) {} // one game it can't write leaves the rest
    onProgress?.call(++done);
  }
  return n;
}

/// Changes the manual layer: what a person set by hand (a name, launch
/// options, the program to run).
void editManual(Directory game, void Function(Map<String, dynamic> meta) edit, {LayerView? view}) {
  final meta = loadLayer(game, layerManual);
  edit(meta);
  saveLayer(game, layerManual, meta, view: view);
}

/// Whether the custom art a person picked (kept in the app's own data, so a
/// manual edit) shows for a game whose shown data is [meta]: only when manual
/// edits are shown and rank above the layer its cover came from.
bool customArtShown(Map<String, dynamic> meta, [LayerView? view]) {
  final v = view ?? LayerView.current;
  if (v.off.contains(layerManual)) return false;
  final from = meta[coverFromKey];
  return from is! String || !allLayers.contains(from) || v.rank(layerManual) < v.rank(from);
}
