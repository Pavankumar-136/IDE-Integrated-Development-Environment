import 'node_runtime.dart';
import 'workspace_edits.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

class ToolClient {
  final Process process;
  final pending = <int, Completer<dynamic>>{};
  final events = StreamController<Map<String, dynamic>>.broadcast();
  int sequence = 0;
  ToolClient(this.process) {
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            try {
              final data = jsonDecode(line) as Map<String, dynamic>;
              if (data.containsKey('event')) {
                events.add(Map<String, dynamic>.from(data['event'] as Map));
              } else {
                final c = pending.remove(data['id']);
                if (c == null) return;
                if (data.containsKey('error')) {
                  c.completeError(Exception(data['error']));
                } else {
                  c.complete(data['result']);
                }
              }
            } catch (_) {}
          },
          onDone: () {
            for (final c in pending.values) {
              c.completeError(Exception('Tool process ended'));
            }
            pending.clear();
          },
        );
    process.stderr
        .transform(utf8.decoder)
        .listen((s) => events.add({'stderr': s}));
  }
  static Future<ToolClient> open(String host) async =>
      ToolClient(await Process.start(nodeExecutable(), [host]));
  Future<dynamic> request(
    String operation, {
    String? method,
    dynamic params,
    String? kind,
    String? command,
    List<String>? args,
    String? cwd,
    int? requestId,
    dynamic result,
  }) async {
    final id = ++sequence;
    final c = Completer<dynamic>();
    pending[id] = c;
    process.stdin.writeln(
      jsonEncode({
        'id': id,
        'operation': operation,
        'method': ?method,
        'params': ?params,
        'kind': ?kind,
        'command': ?command,
        'args': ?args,
        'cwd': ?cwd,
        'requestId': ?requestId,
        'result': ?result,
      }),
    );
    return c.future.timeout(
      const Duration(seconds: 45),
      onTimeout: () {
        pending.remove(id);
        throw TimeoutException('Adapter did not respond');
      },
    );
  }

  Future<dynamic> call(String method, dynamic params) =>
      request('call', method: method, params: params);
  Future<dynamic> notify(String method, dynamic params) =>
      request('notify', method: method, params: params);
  void dispose() {
    process.stdin.close();
    process.kill();
    events.close();
  }
}

class DeveloperTools extends StatefulWidget {
  final String host, root;
  final File? file;
  final String content;
  final int offset;
  final bool debug;
  final Map<String, Set<int>> breakpoints;
  final ValueChanged<String> onEdit;
  final Map<String, String> documents;
  final ValueChanged<Map<String, String>> onWorkspaceEdit;
  final void Function(String, int, int) onNavigate;
  const DeveloperTools({
    super.key,
    required this.host,
    required this.root,
    required this.file,
    required this.content,
    required this.offset,
    required this.debug,
    required this.breakpoints,
    required this.onEdit,
    required this.documents,
    required this.onWorkspaceEdit,
    required this.onNavigate,
  });
  @override
  State<DeveloperTools> createState() => _DeveloperToolsState();
}

class _DeveloperToolsState extends State<DeveloperTools> {
  late final TextEditingController command = TextEditingController(
    text: 'dart',
  );
  late final TextEditingController args = TextEditingController(
    text: widget.debug
        ? '["debug_adapter"]'
        : '["language-server","--protocol=lsp"]',
  );
  late final TextEditingController config = TextEditingController(
    text: jsonEncode({'program': widget.file?.path ?? '', 'cwd': widget.root}),
  );
  final line = TextEditingController();
  final symbol = TextEditingController();
  ToolClient? client;
  StreamSubscription<Map<String, dynamic>>? subscription;
  Completer<void>? initialized;
  int thread = 1;
  int? frame;
  List<dynamic> diagnostics = [];
  bool running = false;
  bool busy = false;
  final output = <String>[];
  @override
  void dispose() {
    subscription?.cancel();
    client?.dispose();
    command.dispose();
    args.dispose();
    config.dispose();
    line.dispose();
    symbol.dispose();
    super.dispose();
  }

  void show(dynamic data) {
    if (!mounted) return;
    final text = data is String
        ? data
        : const JsonEncoder.withIndent('  ').convert(data);
    setState(() {
      output.add(text);
      if (output.length > 200) output.removeAt(0);
    });
  }

  Map<String, dynamic> get position {
    final before = widget.content.substring(
      0,
      widget.offset.clamp(0, widget.content.length),
    );
    final lines = before.split('\n');
    return {'line': lines.length - 1, 'character': lines.last.length};
  }

  Future<void> start() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      client?.dispose();
      final c = await ToolClient.open(widget.host);
      client = c;
      initialized = Completer<void>();
      subscription = c.events.stream.listen((event) {
        if (event['event'] == 'initialized' &&
            !(initialized?.isCompleted ?? true)) {
          initialized!.complete();
        }
        if (event['method'] == 'textDocument/publishDiagnostics' &&
            event['params']?['uri'] == widget.file?.uri.toString()) {
          diagnostics = List<dynamic>.from(
            event['params']['diagnostics'] as List? ?? [],
          );
        }
        if (event['event'] == 'stopped') {
          thread = event['body']?['threadId'] as int? ?? 1;
          frame = null;
        }
        show(event);
      });
      final arguments = List<String>.from(jsonDecode(args.text) as List);
      await c.request(
        'start',
        kind: widget.debug ? 'dap' : 'lsp',
        command: command.text.trim(),
        args: arguments,
        cwd: widget.root,
      );
      if (widget.debug) {
        final caps = await c.call('initialize', {
          'adapterID': 'dart',
          'linesStartAt1': true,
          'columnsStartAt1': true,
          'pathFormat': 'path',
        });
        final launch = c.call('launch', jsonDecode(config.text));
        // Launch can remain pending until configurationDone.
        launch.ignore();
        await initialized!.future.timeout(const Duration(seconds: 30));
        final points = Map<String, Set<int>>.from(widget.breakpoints);
        final manual = int.tryParse(line.text);
        if (widget.file != null && manual != null && manual > 0) {
          points[widget.file!.path] = {...?points[widget.file!.path], manual};
        }
        for (final entry in points.entries) {
          await c.call('setBreakpoints', {
            'source': {'path': entry.key},
            'breakpoints': [
              for (final n in entry.value) {'line': n},
            ],
          });
        }
        if (caps is Map && caps['supportsConfigurationDoneRequest'] == true) {
          await c.call('configurationDone', {});
        }
        await launch;
      } else {
        final uri = Directory(widget.root).uri.toString();
        await c.call('initialize', {
          'processId': null,
          'rootUri': uri,
          'capabilities': {},
        });
        await c.notify('initialized', {});
        if (widget.file != null) {
          await c.notify('textDocument/didOpen', {
            'textDocument': {
              'uri': widget.file!.uri.toString(),
              'languageId': language(widget.file!.path),
              'version': 1,
              'text': widget.content,
            },
          });
        }
      }
      if (mounted) setState(() => running = true);
      show('Adapter started.');
    } catch (e) {
      show('$e');
      client?.dispose();
      client = null;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String language(String path) {
    final ext = path.split('.').last.toLowerCase();
    return {
          'dart': 'dart',
          'js': 'javascript',
          'ts': 'typescript',
          'py': 'python',
          'java': 'java',
          'html': 'html',
          'css': 'css',
          'json': 'json',
          'sql': 'sql',
          'md': 'markdown',
        }[ext] ??
        ext;
  }

  Future<void> invoke(String method) async {
    final c = client;
    if (c == null) return;
    try {
      dynamic params;
      if (widget.debug) {
        params = switch (method) {
          'stackTrace' => {'threadId': thread},
          'variables' => {'variablesReference': int.tryParse(symbol.text) ?? 0},
          'scopes' => {'frameId': int.tryParse(symbol.text) ?? frame ?? 0},
          _ => {'threadId': thread},
        };
      } else {
        if (widget.file == null) return;
        params = {
          'textDocument': {'uri': widget.file!.uri.toString()},
          if (method != 'textDocument/documentSymbol' &&
              method != 'textDocument/formatting' &&
              method != 'textDocument/codeAction')
            'position': position,
          if (method == 'textDocument/formatting')
            'options': {'tabSize': 2, 'insertSpaces': true},
          if (method == 'textDocument/codeAction')
            'range': {'start': position, 'end': position},
          if (method == 'textDocument/codeAction')
            'context': {'diagnostics': []},

          if (method == 'textDocument/references')
            'context': {'includeDeclaration': true},
          if (method == 'textDocument/rename') 'newName': symbol.text,
        };
      }
      final result = await c.call(method, params);
      if (method == 'stackTrace' &&
          result is Map &&
          result['stackFrames'] is List &&
          (result['stackFrames'] as List).isNotEmpty) {
        frame = result['stackFrames'][0]['id'] as int?;
      }
      if (!widget.debug && mounted) await handleEdit(method, result);
      show(result);
    } catch (e) {
      show('$e');
    }
  }

  int offsetAt(dynamic p) {
    final lines = widget.content.split('\n');
    final line = (p['line'] as int).clamp(0, lines.length - 1);
    var offset = 0;
    for (var i = 0; i < line; i++) {
      offset += lines[i].length + 1;
    }
    return offset + (p['character'] as int).clamp(0, lines[line].length);
  }

  Future<void> handleEdit(String method, dynamic result) async {
    if (result == null) return;
    List<dynamic>? edits;
    if (method == 'textDocument/formatting' && result is List) edits = result;
    if (method == 'textDocument/rename' && result is Map) {
      await previewWorkspace(result);
      return;
    }
    if (method == 'textDocument/codeAction' &&
        result is List &&
        result.isNotEmpty) {
      final choice = await showDialog<dynamic>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Code actions'),
          children: [
            for (final action in result)
              SimpleDialogOption(
                onPressed: action['disabled'] == null
                    ? () => Navigator.pop(ctx, action)
                    : null,
                child: Text(action['title'].toString()),
              ),
          ],
        ),
      );
      if (choice is Map && choice['edit'] is Map && mounted) {
        await previewWorkspace(choice['edit'] as Map);
      } else if (choice != null) {
        show('This action requires a server command.');
      }
      return;
    }
    if ((method == 'textDocument/definition' ||
            method == 'textDocument/references') &&
        mounted) {
      final locations = result is List ? result : [result];
      final choices = locations
          .where(
            (e) => e is Map && (e['uri'] != null || e['targetUri'] != null),
          )
          .toList();
      if (choices.isEmpty) return;
      final choice = await showDialog<dynamic>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Locations'),
          children: [
            for (final item in choices.take(100))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, item),
                child: Text((item['uri'] ?? item['targetUri']).toString()),
              ),
          ],
        ),
      );
      if (choice is Map && mounted) {
        final uri = (choice['uri'] ?? choice['targetUri']).toString();
        final pos =
            (choice['range'] ??
            choice['targetSelectionRange'] ??
            choice['targetRange'])['start'];
        if (uri.startsWith('file:')) {
          widget.onNavigate(uri, pos['line'] as int, pos['character'] as int);
          Navigator.pop(context);
        }
      }
      return;
    }
    if (method == 'textDocument/completion') {
      final items = result is List
          ? result
          : result is Map
          ? result['items'] as List?
          : null;
      if (items == null || items.isEmpty || !mounted) return;
      final choice = await showDialog<dynamic>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Completion'),
          children: [
            for (final item in items.take(100))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, item),
                child: Text('${item['label']}'),
              ),
          ],
        ),
      );
      if (choice == null) return;
      final edit = choice['textEdit'];
      if (edit is Map && edit['range'] != null) {
        edits = [
          {'range': edit['range'], 'newText': edit['newText']},
        ];
      } else {
        final at = widget.offset.clamp(0, widget.content.length);
        var start = at;
        while (start > 0 &&
            RegExp(r'[\w$]').hasMatch(widget.content[start - 1])) {
          start--;
        }
        await previewText(
          widget.content.replaceRange(
            start,
            at,
            (choice['insertText'] ?? choice['label']).toString(),
          ),
        );
        return;
      }
    }
    if (edits == null || edits.isEmpty) return;
    final replacements = <(int, int, String)>[];
    for (final e in edits) {
      if (e['range'] == null || e['newText'] == null) return;
      replacements.add((
        offsetAt(e['range']['start']),
        offsetAt(e['range']['end']),
        e['newText'].toString(),
      ));
    }
    replacements.sort((a, b) => b.$1.compareTo(a.$1));
    var text = widget.content;
    for (final e in replacements) {
      text = text.replaceRange(e.$1, e.$2, e.$3);
    }
    await previewText(text);
  }

  Future<void> previewWorkspace(Map edit) async {
    final changes = WorkspaceEdits.documents(edit);
    if (changes.isEmpty) return;
    final originals = <String, String>{};
    final updated = <String, String>{};
    for (final entry in changes.entries) {
      final uri = Uri.parse(entry.key);
      if (uri.scheme != 'file') {
        throw Exception('Only local documents can be edited');
      }
      final text =
          widget.documents[entry.key] ?? await File.fromUri(uri).readAsString();
      originals[entry.key] = text;
      updated[entry.key] = WorkspaceEdits.apply(text, entry.value);
    }
    if (!mounted) return;
    var selected = updated.keys.first;
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Review workspace changes'),
          content: SizedBox(
            width: 760,
            height: 420,
            child: Column(
              children: [
                DropdownButton<String>(
                  isExpanded: true,
                  value: selected,
                  items: [
                    for (final uri in updated.keys)
                      DropdownMenuItem(
                        value: uri,
                        child: Text(
                          Uri.parse(uri).toFilePath(),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) update(() => selected = v);
                  },
                ),
                Expanded(
                  child: Row(
                    children: [
                      for (final part in [
                        ('Current', originals),
                        ('Proposed', updated),
                      ])
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(part.$1),
                              Expanded(
                                child: SingleChildScrollView(
                                  child: SelectableText(
                                    part.$2[selected]!,
                                    style: const TextStyle(
                                      fontFamily: 'Consolas',
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply to editors'),
            ),
          ],
        ),
      ),
    );
    if (approved == true && mounted) {
      widget.onWorkspaceEdit(updated);
      Navigator.pop(context);
    }
  }

  Future<void> previewText(String text) async {
    if (!mounted) return;
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Review editor change'),
        content: SizedBox(
          width: 700,
          height: 380,
          child: Row(
            children: [
              for (final part in [
                ('Current', widget.content),
                ('Proposed', text),
              ])
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(part.$1),
                      Expanded(
                        child: SingleChildScrollView(
                          child: SelectableText(
                            part.$2,
                            style: const TextStyle(
                              fontFamily: 'Consolas',
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (apply == true && mounted) {
      widget.onEdit(text);
      Navigator.pop(context);
    }
  }

  Future<void> stop() async {
    final c = client;
    if (c == null) return;
    try {
      if (widget.debug) {
        await c.call('disconnect', {'terminateDebuggee': true});
      } else {
        await c.call('shutdown', null);
        await c.notify('exit', null);
      }
    } catch (_) {}
    await subscription?.cancel();
    c.dispose();
    client = null;
    if (mounted) setState(() => running = false);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.debug ? 'Debug session' : 'Language services'),
    content: SizedBox(
      width: 680,
      height: 480,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!running) ...[
            TextField(
              controller: command,
              decoration: const InputDecoration(
                labelText: 'Adapter executable',
              ),
            ),
            TextField(
              controller: args,
              decoration: const InputDecoration(
                labelText: 'Arguments as JSON array',
              ),
            ),
            if (widget.debug) ...[
              TextField(
                controller: config,
                decoration: const InputDecoration(
                  labelText: 'Launch configuration as JSON',
                ),
              ),
              TextField(
                controller: line,
                decoration: const InputDecoration(
                  labelText: 'Additional breakpoint line (optional)',
                ),
              ),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: busy ? null : start,
                child: const Text('Start'),
              ),
            ),
          ] else ...[
            Wrap(
              spacing: 6,
              children: [
                for (final pair
                    in widget.debug
                        ? [
                            ('Continue', 'continue'),
                            ('Pause', 'pause'),
                            ('Over', 'next'),
                            ('Into', 'stepIn'),
                            ('Out', 'stepOut'),
                            ('Stack', 'stackTrace'),
                            ('Variables', 'variables'),
                            ('Scopes', 'scopes'),
                          ]
                        : [
                            ('Complete', 'textDocument/completion'),
                            ('Hover', 'textDocument/hover'),
                            ('Definition', 'textDocument/definition'),
                            ('References', 'textDocument/references'),
                            ('Symbols', 'textDocument/documentSymbol'),
                            ('Rename', 'textDocument/rename'),
                            ('Format', 'textDocument/formatting'),
                            ('Actions', 'textDocument/codeAction'),
                          ])
                  OutlinedButton(
                    onPressed: () => invoke(pair.$2),
                    child: Text(pair.$1),
                  ),
              ],
            ),
            TextField(
              controller: symbol,
              decoration: InputDecoration(
                labelText: widget.debug
                    ? 'Variables reference'
                    : 'New symbol name for rename',
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: stop, child: const Text('Stop')),
            ),
          ],
          const Divider(),
          Expanded(
            child: ListView(
              reverse: true,
              children: [
                for (final item in output.reversed)
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: SelectableText(
                      item,
                      style: const TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}
