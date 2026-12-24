import 'dart:async';
import 'dart:io';

import 'developer_tools.dart';

class LanguageSession {
  final ToolClient client;
  final String language;
  final void Function(String, List<dynamic>) onDiagnostics;
  final void Function(String) onMessage;
  final versions = <String, int>{};
  final contents = <String, String>{};
  StreamSubscription<Map<String, dynamic>>? subscription;

  LanguageSession(
    this.client,
    this.language,
    this.onDiagnostics,
    this.onMessage,
  );

  static String languageFor(String path) =>
      switch (path.split('.').last.toLowerCase()) {
        'dart' => 'dart',
        'js' || 'jsx' => 'javascript',
        'ts' || 'tsx' => 'typescript',
        'py' => 'python',
        'java' => 'java',
        'html' => 'html',
        'css' => 'css',
        'json' => 'json',
        'yaml' || 'yml' => 'yaml',
        'md' || 'markdown' => 'markdown',
        _ => 'plaintext',
      };

  static Future<LanguageSession> start({
    required String host,
    required String root,
    required String language,
    required String command,
    required List<String> args,
    required void Function(String, List<dynamic>) onDiagnostics,
    required void Function(String) onMessage,
    required Future<bool> Function(Map) onWorkspaceEdit,
  }) async {
    final client = await ToolClient.open(host);
    final session = LanguageSession(client, language, onDiagnostics, onMessage);
    session.subscription = client.events.stream.listen((event) {
      if (event['method'] == 'textDocument/publishDiagnostics' &&
          event['params'] is Map) {
        final params = event['params'] as Map;
        onDiagnostics(
          params['uri'].toString(),
          List<dynamic>.from(params['diagnostics'] as List? ?? []),
        );
      }
      if (event['method'] == 'workspace/applyEdit' && event['id'] is int) {
        final params = event['params'];
        final edit = params is Map ? params['edit'] : null;
        unawaited(() async {
          try {
            final applied = edit is Map && await onWorkspaceEdit(edit);
            await client.request(
              'respond',
              requestId: event['id'] as int,
              result: {
                'applied': applied,
                if (!applied)
                  'failureReason': 'The workspace edit was rejected.',
              },
            );
          } catch (error) {
            await client.request(
              'respond',
              requestId: event['id'] as int,
              result: {'applied': false, 'failureReason': '$error'},
            );
            onMessage('Language server edit failed: $error');
          }
        }());
      }
      if (event['stderr'] != null || event['error'] != null) {
        onMessage('${event['stderr'] ?? event['error']}');
      }
    });
    try {
      await client.request(
        'start',
        kind: 'lsp',
        command: command,
        args: args,
        cwd: root,
      );
      await client.call('initialize', {
        'processId': null,
        'rootUri': Directory(root).uri.toString(),
        'workspaceFolders': [
          {
            'uri': Directory(root).uri.toString(),
            'name':
                Directory(root).uri.pathSegments
                    .where((s) => s.isNotEmpty)
                    .lastOrNull ??
                root,
          },
        ],
        'capabilities': {
          'workspace': {
            'applyEdit': true,
            'configuration': true,
            'workspaceFolders': true,
            'workspaceEdit': {
              'documentChanges': true,
              'resourceOperations': ['create', 'rename', 'delete'],
              'failureHandling': 'transactional',
            },
          },
          'textDocument': {
            'completion': {
              'completionItem': {'snippetSupport': false},
            },
            'hover': {},
            'definition': {},
            'references': {},
            'documentFormatting': {},
            'rename': {'prepareSupport': true},
            'codeAction': {
              'codeActionLiteralSupport': {
                'codeActionKind': {
                  'valueSet': ['quickfix', 'refactor', 'source'],
                },
              },
            },
          },
        },
      });
      await client.notify('initialized', {});
      return session;
    } catch (_) {
      session.dispose();
      rethrow;
    }
  }

  Future<void> update(File file, String text) async {
    final uri = file.uri.toString();
    if (languageFor(file.path) != language || contents[uri] == text) return;
    final version = (versions[uri] ?? 0) + 1;
    versions[uri] = version;
    contents[uri] = text;
    if (version == 1) {
      await client.notify('textDocument/didOpen', {
        'textDocument': {
          'uri': uri,
          'languageId': language,
          'version': version,
          'text': text,
        },
      });
    } else {
      await client.notify('textDocument/didChange', {
        'textDocument': {'uri': uri, 'version': version},
        'contentChanges': [
          {'text': text},
        ],
      });
    }
  }

  Future<dynamic> request(
    String method,
    File file,
    String text,
    int offset,
  ) async {
    await update(file, text);
    final prefix = text.substring(0, offset.clamp(0, text.length)).split('\n');
    return client.call(method, {
      'textDocument': {'uri': file.uri.toString()},
      'position': {'line': prefix.length - 1, 'character': prefix.last.length},
      if (method == 'textDocument/references')
        'context': {'includeDeclaration': true},
    });
  }

  void dispose() {
    subscription?.cancel();
    client.dispose();
  }
}
