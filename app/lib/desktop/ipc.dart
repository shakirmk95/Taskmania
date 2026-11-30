import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Single-instance channel for the desktop app: a unix socket owned by the main (tray) process.
/// A second launch, the sticky-note windows and the CLI send one-line commands to it:
/// `show`, `quit`, `reload`, `link taskmania://...`, `sticky today|agenda|quickadd`.
class DesktopIpc {
  static String get socketPath {
    final dir = Platform.environment['XDG_RUNTIME_DIR'];
    final user = Platform.environment['USER'] ?? 'user';
    return dir != null && dir.isNotEmpty ? p.join(dir, 'taskmania.sock') : '/tmp/taskmania-$user.sock';
  }

  ServerSocket? _server;

  /// Becomes the primary instance. Returns false if another live instance owns the socket.
  Future<bool> listen(void Function(String command, String arg) onCommand) async {
    final path = socketPath;
    if (await send('ping')) return false;
    final f = File(path);
    if (await f.exists()) await f.delete(); // stale socket from a crash
    _server = await ServerSocket.bind(InternetAddress(path, type: InternetAddressType.unix), 0);
    _server!.listen((client) {
      client.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        final i = line.indexOf(' ');
        final cmd = i < 0 ? line : line.substring(0, i);
        final arg = i < 0 ? '' : line.substring(i + 1);
        if (cmd != 'ping') onCommand(cmd, arg);
      }, onDone: client.destroy, onError: (_) => client.destroy());
    });
    return true;
  }

  /// Sends a command to the primary instance; false if none is running.
  static Future<bool> send(String command, [String arg = '']) async {
    final path = socketPath;
    if (!await File(path).exists()) return false;
    try {
      final s = await Socket.connect(InternetAddress(path, type: InternetAddressType.unix), 0)
          .timeout(const Duration(seconds: 2));
      s.write(arg.isEmpty ? '$command\n' : '$command $arg\n');
      await s.flush();
      await s.close();
      return true;
    } catch (e) {
      debugPrint('ipc send failed: $e');
      return false;
    }
  }

  Future<void> close() async {
    await _server?.close();
    try {
      await File(socketPath).delete();
    } catch (_) {}
  }
}
