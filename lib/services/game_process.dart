import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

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
const _invalidHandle = -1;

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

/// The game's processes now: the ones in [known] still running, and every
/// process started by one of them, however deep. A process whose launcher
/// already exited stays counted, because it was seen as a child before.
Set<int> gameProcesses(Set<int> known) {
  final all = _allProcesses();
  final tree = {for (final pid in known) if (all.containsKey(pid)) pid};
  var grew = true;
  while (grew) {
    grew = false;
    for (final MapEntry(key: pid, value: (parent, _)) in all.entries) {
      if (!tree.contains(pid) && tree.contains(parent) && pid != parent) {
        tree.add(pid);
        grew = true;
      }
    }
  }
  return tree;
}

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
