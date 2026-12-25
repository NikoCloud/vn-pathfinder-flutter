import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

/// Following a running game on Windows (#57): not just the program the app
/// launched, but every process it starts. Many games hand over to another
/// process and exit (launchers, `Game.exe` stubs, NW.js and Electron), and a
/// game that failed can leave its program open on an error. So the app asks
/// Windows which processes belong to the game, whether any of them has a
/// window, and whether one is showing an error dialog.

final class _ProcessEntry extends Struct {
  @Uint32()
  external int dwSize;
  @Uint32()
  external int cntUsage;
  @Uint32()
  external int th32ProcessID;
  @IntPtr()
  external int th32DefaultHeapID;
  @Uint32()
  external int th32ModuleID;
  @Uint32()
  external int cntThreads;
  @Uint32()
  external int th32ParentProcessID;
  @Int32()
  external int pcPriClassBase;
  @Uint32()
  external int dwFlags;
  @Array(260)
  external Array<Uint16> szExeFile;
}

final _kernel32 = DynamicLibrary.open('kernel32.dll');
final _user32 = DynamicLibrary.open('user32.dll');

final _createSnapshot =
    _kernel32.lookupFunction<IntPtr Function(Uint32, Uint32), int Function(int, int)>('CreateToolhelp32Snapshot');
final _processFirst = _kernel32.lookupFunction<Int32 Function(IntPtr, Pointer<_ProcessEntry>), int Function(int, Pointer<_ProcessEntry>)>(
    'Process32FirstW');
final _processNext = _kernel32.lookupFunction<Int32 Function(IntPtr, Pointer<_ProcessEntry>), int Function(int, Pointer<_ProcessEntry>)>(
    'Process32NextW');
final _closeHandle = _kernel32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _openProcess = _kernel32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
final _terminateProcess = _kernel32.lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>('TerminateProcess');
final _processTimes = _kernel32.lookupFunction<
    Int32 Function(IntPtr, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
    int Function(int, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)>('GetProcessTimes');
final _imageName = _kernel32.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>),
    int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)>('QueryFullProcessImageNameW');

final _enumWindows = _user32.lookupFunction<Int32 Function(Pointer<NativeFunction<Int32 Function(IntPtr, IntPtr)>>, IntPtr),
    int Function(Pointer<NativeFunction<Int32 Function(IntPtr, IntPtr)>>, int)>('EnumWindows');
final _windowPid =
    _user32.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');
final _isVisible = _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsWindowVisible');
final _className =
    _user32.lookupFunction<Int32 Function(IntPtr, Pointer<Utf16>, Int32), int Function(int, Pointer<Utf16>, int)>('GetClassNameW');
final _setForeground = _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('SetForegroundWindow');

const _snapProcess = 0x2;
const _processTerminate = 0x0001;
const _queryLimited = 0x1000;
const _invalidHandle = -1;

/// [folder] the ways Windows may spell it in a running program's path,
/// lowercase and ending in a separator. A program on a mapped network drive
/// (`S:\Games`) runs under the share's own name (`\\server\share\Games`), so
/// comparing with the drive letter alone never finds it.
List<String> folderSpellings(String folder, {String? Function(String drive) shareOf = _shareOf}) {
  String asPrefix(String f) {
    final n = p.normalize(f).toLowerCase();
    return n.endsWith(p.separator) ? n : '$n${p.separator}';
  }

  final drive = RegExp(r'^([A-Za-z]:)[\\/]').firstMatch(folder)?.group(1);
  final share = drive == null ? null : shareOf(drive);
  return [asPrefix(folder), if (share != null && share.isNotEmpty) asPrefix('$share\\${folder.substring(3)}')];
}

/// The network share a drive letter ("S:") stands for, or null for a drive
/// that isn't one.
String? _shareOf(String drive) {
  if (!Platform.isWindows) return null;
  final name = drive.toNativeUtf16();
  final out = calloc<Uint16>(1024).cast<Utf16>();
  final size = calloc<Uint32>()..value = 1024;
  try {
    return _wnetConnection(name, out, size) == 0 ? out.toDartString() : null;
  } finally {
    calloc.free(name);
    calloc.free(out);
    calloc.free(size);
  }
}

final _wnetConnection = DynamicLibrary.open('mpr.dll').lookupFunction<
    Uint32 Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Uint32>),
    int Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Uint32>)>('WNetGetConnectionW');

/// A game already running from one of [folders], though this run of the app
/// didn't start it: its folder, its processes and when it started. Only one
/// with a window counts. For a game left open when the app closed, or opened
/// from Explorer.
({String folder, Set<int> pids, DateTime started})? runningGameIn(Iterable<String> folders) {
  if (!Platform.isWindows) return null;
  final shares = <String, String?>{};
  String? shareOf(String drive) => shares.putIfAbsent(drive, () => _shareOf(drive));
  final spelled = [
    for (final f in folders) (f, folderSpellings(f, shareOf: shareOf)),
  ];
  for (final pid in _allProcesses().keys) {
    if (pid == 0 || pid == 4 || pid == pidSelf) continue;
    final info = _processInfo(pid);
    if (info == null || info.$2.isEmpty) continue;
    final path = p.normalize(info.$2).toLowerCase();
    for (final (folder, prefixes) in spelled) {
      if (!prefixes.any(path.startsWith)) continue;
      final pids = gameProcesses({pid});
      if (windowsOf(pids).window) return (folder: folder, pids: pids, started: info.$1);
      break;
    }
  }
  return null;
}

/// Every process Windows has: pid → (parent pid, exe name).
Map<int, (int, String)> _allProcesses() {
  final out = <int, (int, String)>{};
  if (!Platform.isWindows) return out;
  final snap = _createSnapshot(_snapProcess, 0);
  if (snap == _invalidHandle || snap == 0) return out;
  final entry = calloc<_ProcessEntry>();
  try {
    entry.ref.dwSize = sizeOf<_ProcessEntry>();
    var ok = _processFirst(snap, entry);
    while (ok != 0) {
      final e = entry.ref;
      final chars = <int>[];
      for (var i = 0; i < 260; i++) {
        final c = e.szExeFile[i];
        if (c == 0) break;
        chars.add(c);
      }
      out[e.th32ProcessID] = (e.th32ParentProcessID, String.fromCharCodes(chars));
      ok = _processNext(snap, entry);
    }
  } finally {
    calloc.free(entry);
    _closeHandle(snap);
  }
  return out;
}

/// When a process started, and the program it runs. Null when Windows won't
/// say (it ended, or it belongs to the system).
(DateTime, String)? _processInfo(int pid) {
  final h = _openProcess(_queryLimited, 0, pid);
  if (h == 0) return null;
  final times = calloc<Uint64>(4);
  final name = calloc<Uint16>(1024).cast<Utf16>();
  final size = calloc<Uint32>()..value = 1024;
  try {
    if (_processTimes(h, times, times + 1, times + 2, times + 3) == 0) return null;
    // FILETIME: 100 ns steps since 1601.
    final started = DateTime.fromMillisecondsSinceEpoch(times.value ~/ 10000 - 11644473600000);
    final path = _imageName(h, 0, name, size) != 0 ? name.toDartString(length: size.value) : '';
    return (started, path);
  } finally {
    calloc.free(times);
    calloc.free(name);
    calloc.free(size);
    _closeHandle(h);
  }
}

/// The game's processes now: the ones in [known] still running, and every
/// process started by one of them, however deep. A process whose launcher
/// already exited stays counted, because it was seen as a child before.
///
/// Windows hands an ended process's number to the next program, and keeps a
/// process's parent number after the parent ends, so numbers alone can join
/// unrelated programs (system ones too) to the game. So a child counts only
/// if it started after its parent; and with [born] (each process's start
/// time, kept between calls), a known number now on a different process is
/// dropped.
///
/// Many games start through a stub that launches the real game and exits,
/// sometimes before the first look (#72). So with [since] (the launch), a
/// process started after it whose parent is one of [seen] (every process the
/// game ever had, ended or not) counts too; and with [folder], so does one
/// started after it whose program is in the game's folder.
Set<int> gameProcesses(Set<int> known,
    {Set<int> seen = const {}, DateTime? since, String? folder, Map<int, DateTime>? born}) {
  final all = _allProcesses();
  _before.removeWhere((pid) => !all.containsKey(pid));
  final info = <int, (DateTime, String)?>{};
  (DateTime, String)? infoOf(int pid) => info.putIfAbsent(pid, () => _processInfo(pid));
  // A little early, for clocks that round.
  final after = since?.subtract(const Duration(seconds: 2));
  bool startedAfter(int pid) {
    if (after == null) return true;
    final i = infoOf(pid);
    return i != null && !i.$1.isBefore(after);
  }

  final tree = <int>{};
  for (final pid in known) {
    if (!all.containsKey(pid)) continue;
    final was = born?[pid];
    if (was != null) {
      final now = infoOf(pid)?.$1;
      if (now != null && now != was) continue; // the number moved on to another program
    }
    tree.add(pid);
  }

  // A child of [parent] that started after it (and after the launch).
  bool childOf(int pid, int parent) {
    final c = infoOf(pid);
    if (c == null || !startedAfter(pid)) return false;
    final pt = born?[parent] ?? infoOf(parent)?.$1;
    return pt == null || !c.$1.isBefore(pt.subtract(const Duration(seconds: 1)));
  }

  void grow() {
    var grew = true;
    while (grew) {
      grew = false;
      for (final MapEntry(key: pid, value: (parent, _)) in all.entries) {
        if (tree.contains(pid) || pid == parent || pid == pidSelf) continue;
        final ours = (tree.contains(parent) && childOf(pid, parent)) ||
            (after != null && seen.contains(parent) && !all.containsKey(parent) && startedAfter(pid));
        if (ours) {
          tree.add(pid);
          grew = true;
        }
      }
    }
  }

  grow();
  if (folder != null && after != null) {
    final roots = folderSpellings(folder);
    var added = false;
    for (final pid in all.keys) {
      if (tree.contains(pid) || pid == 0 || pid == 4 || pid == pidSelf || _before.contains(pid)) continue;
      if (!startedAfter(pid)) {
        // Running since before the launch: never the game; not asked again.
        if (infoOf(pid) != null) _before.add(pid);
        continue;
      }
      final path = infoOf(pid)?.$2 ?? '';
      if (path.isNotEmpty && roots.any(p.normalize(path).toLowerCase().startsWith)) {
        tree.add(pid);
        added = true;
      }
    }
    if (added) grow();
  }
  if (born != null) {
    born.removeWhere((pid, _) => !all.containsKey(pid));
    for (final pid in tree) {
      final t = born[pid] ?? infoOf(pid)?.$1;
      if (t != null) born[pid] = t;
    }
  }
  return tree;
}

/// Processes found running since before the launch being followed, so the
/// folder search doesn't ask Windows about them on every look.
final _before = <int>{};

/// This app's own process, never part of a game.
final pidSelf = pid;

/// What the game's processes show on screen.
class GameWindows {
  /// A visible window that isn't a dialog: the game is up.
  final bool window;

  /// A visible standard Windows dialog (class `#32770`): an error, usually.
  final bool dialog;

  /// The dialog's window, to bring to the front.
  final int dialogHandle;

  /// Unreal's crash reporter is among the processes.
  final bool crashReporter;

  const GameWindows({this.window = false, this.dialog = false, this.dialogHandle = 0, this.crashReporter = false});
}

Set<int> _lookFor = {};
bool _sawWindow = false, _sawDialog = false;
int _dialog = 0;

int _onWindow(int hwnd, int _) {
  if (_isVisible(hwnd) == 0) return 1;
  final pid = calloc<Uint32>();
  try {
    _windowPid(hwnd, pid);
    if (!_lookFor.contains(pid.value)) return 1;
  } finally {
    calloc.free(pid);
  }
  final name = calloc<Uint16>(64).cast<Utf16>();
  try {
    final n = _className(hwnd, name, 64);
    final cls = n > 0 ? name.toDartString(length: n) : '';
    if (cls == '#32770') {
      _sawDialog = true;
      _dialog = hwnd;
    } else {
      _sawWindow = true;
    }
  } finally {
    calloc.free(name);
  }
  return 1;
}

final _callback = Pointer.fromFunction<Int32 Function(IntPtr, IntPtr)>(_onWindow, 0);

/// Windows belonging to [pids].
GameWindows windowsOf(Set<int> pids) {
  if (!Platform.isWindows || pids.isEmpty) return const GameWindows();
  _lookFor = pids;
  _sawWindow = _sawDialog = false;
  _dialog = 0;
  _enumWindows(_callback, 0);
  final names = _allProcesses();
  final reporter = pids.any((p) => (names[p]?.$2.toLowerCase() ?? '').startsWith('crashreportclient'));
  return GameWindows(window: _sawWindow, dialog: _sawDialog, dialogHandle: _dialog, crashReporter: reporter);
}

/// Brings a window to the front.
void bringToFront(int hwnd) {
  if (Platform.isWindows && hwnd != 0) _setForeground(hwnd);
}

/// Ends every process in [pids].
void endProcesses(Set<int> pids) {
  if (!Platform.isWindows) return;
  for (final pid in pids) {
    final h = _openProcess(_processTerminate, 0, pid);
    if (h == 0) continue;
    _terminateProcess(h, 1);
    _closeHandle(h);
  }
}
