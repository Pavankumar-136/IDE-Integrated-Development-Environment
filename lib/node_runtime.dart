import 'dart:io';

String nodeExecutable() {
  final bundled = File.fromUri(
    File(Platform.resolvedExecutable).parent.uri.resolve('node/node.exe'),
  );
  return Platform.isWindows && bundled.existsSync() ? bundled.path : 'node';
}
