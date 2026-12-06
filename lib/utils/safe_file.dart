// Plain Dart (no Flutter), so background jobs and tools can use it.
import 'dart:io';

/// Saving a file so a crash or power cut can't leave it half written: the
/// text goes to a temporary file beside it, which then takes its place in one
/// step. Either the old file or the new one is there, never a cut-off one.
void writeAtomicSync(File file, String text) {
  file.parent.createSync(recursive: true);
  final tmp = File('${file.path}.tmp');
  tmp.writeAsStringSync(text, flush: true);
  tmp.renameSync(file.path);
}

Future<void> writeAtomic(File file, String text) async {
  await file.parent.create(recursive: true);
  final tmp = File('${file.path}.tmp');
  await tmp.writeAsString(text, flush: true);
  await tmp.rename(file.path);
}

/// Keeps a copy of [file] that couldn't be read, before the app writes over
/// it with defaults, so what was in it isn't lost without a trace. Returns a
/// line for the log.
String keepUnreadable(File file, Object error) {
  try {
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    final copy = file.copySync('${file.path}.unreadable-$stamp');
    return "${file.path} couldn't be read ($error); kept a copy as ${copy.path}";
  } catch (e) {
    return "${file.path} couldn't be read ($error), and keeping a copy failed: $e";
  }
}
