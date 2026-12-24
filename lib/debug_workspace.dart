import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'developer_tools.dart';

class DebugWorkspace extends StatefulWidget {
  final String host, root;
  final String? program;
  final Map<String, Set<int>> breakpoints;
  final void Function(String, int, int) navigate;
  const DebugWorkspace({
    super.key,
    required this.host,
    required this.root,
    required this.program,
    required this.breakpoints,
    required this.navigate,
  });
  @override
  State<DebugWorkspace> createState() => _DebugWorkspaceState();
}

class _DebugWorkspaceState extends State<DebugWorkspace> {
  late final config = TextEditingController(
    text: jsonEncode({'program': widget.program ?? '', 'cwd': widget.root}),
  );
  final adapter = TextEditingController(text: 'dart');
  final arguments = TextEditingController(text: '["debug_adapter"]');
  final expression = TextEditingController();
  final output = <String>[];
  List<dynamic> frames = [], scopes = [], variables = [];
  ToolClient? client;
  StreamSubscription? sub;
  Completer<void>? initialized;
  int thread = 1;
  int? frame;
  bool busy = false, stopped = false;
  void log(dynamic text) {
    if (!mounted) return;
    setState(() {
      output.add(text.toString());
      if (output.length > 500) output.removeAt(0);
    });
  }

  Future<void> start() async {
    if (client != null || busy) return;
    setState(() => busy = true);
    try {
      final c = await ToolClient.open(widget.host);
      client = c;
      initialized = Completer<void>();
      sub = c.events.stream.listen((e) {
        if (e['event'] == 'initialized' &&
            !(initialized?.isCompleted ?? true)) {
          initialized!.complete();
        }
        if (e['event'] == 'stopped') {
          thread = e['body']?['threadId'] as int? ?? 1;
          if (mounted) setState(() => stopped = true);
          loadStack();
        } else if (e['event'] == 'continued') {
          if (mounted) setState(() => stopped = false);
        } else if (e['event'] == 'output') {
          log(e['body']?['output'] ?? '');
        } else if (e['event'] == 'terminated' || e['exited'] != null) {
          if (mounted) {
            setState(() {
              stopped = false;
              frames = [];
              scopes = [];
              variables = [];
            });
          }
          log('Debug session ended.');
        } else if (e['stderr'] != null || e['error'] != null) {
          log(e['stderr'] ?? e['error']);
        }
      });
      await c.request(
        'start',
        kind: 'dap',
        command: adapter.text.trim(),
        args: List<String>.from(jsonDecode(arguments.text) as List),
        cwd: widget.root,
      );
      final caps = await c.call('initialize', {
        'adapterID': 'dart',
        'linesStartAt1': true,
        'columnsStartAt1': true,
        'pathFormat': 'path',
        'supportsVariableType': true,
      });
      final launch = c.call('launch', jsonDecode(config.text));
      launch.ignore();
      await initialized!.future.timeout(const Duration(seconds: 30));
      for (final entry in widget.breakpoints.entries) {
        await c.call('setBreakpoints', {
          'source': {'path': entry.key},
          'breakpoints': [
            for (final line in entry.value) {'line': line},
          ],
        });
      }
      if (caps is Map && caps['supportsConfigurationDoneRequest'] == true) {
        await c.call('configurationDone', {});
      }
      await launch;
      log('Debug session started.');
    } catch (e) {
      log(e);
      sub?.cancel();
      client?.dispose();
      client = null;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> loadStack() async {
    try {
      final result = await client?.call('stackTrace', {'threadId': thread});
      if (result is! Map || !mounted) return;
      final list = List<dynamic>.from(result['stackFrames'] as List? ?? []);
      setState(() {
        frames = list;
        scopes = [];
        variables = [];
        frame = null;
      });
      if (list.isNotEmpty) await selectFrame(list.first as Map);
    } catch (e) {
      log(e);
    }
  }

  Future<void> selectFrame(Map f) async {
    try {
      final id = f['id'] as int;
      final result = await client?.call('scopes', {'frameId': id});
      if (!mounted) return;
      setState(() {
        frame = id;
        scopes = List<dynamic>.from(result?['scopes'] as List? ?? []);
        variables = [];
      });
      final source = f['source'];
      if (source is Map && source['path'] is String) {
        final path = source['path'] as String;
        if (!path.startsWith('dart:') && !path.startsWith('package:')) {
          widget.navigate(
            Uri.file(path, windows: true).toString(),
            (f['line'] as int? ?? 1) - 1,
            (f['column'] as int? ?? 1) - 1,
          );
        }
      }
      if (scopes.isNotEmpty) {
        await loadVariables(scopes.first['variablesReference'] as int);
      }
    } catch (e) {
      log(e);
    }
  }

  Future<void> loadVariables(int ref) async {
    if (ref == 0) return;
    try {
      final result = await client?.call('variables', {
        'variablesReference': ref,
      });
      if (mounted) {
        setState(
          () => variables = List<dynamic>.from(
            result?['variables'] as List? ?? [],
          ),
        );
      }
    } catch (e) {
      log(e);
    }
  }

  Future<void> control(String method) async {
    try {
      await client?.call(method, {'threadId': thread});
      if (mounted && method != 'pause') setState(() => stopped = false);
    } catch (e) {
      log(e);
    }
  }

  Future<void> evaluate() async {
    try {
      final result = await client?.call('evaluate', {
        'expression': expression.text,
        if (frame != null) 'frameId': frame,
        'context': 'repl',
      });
      log(result);
      expression.clear();
    } catch (e) {
      log(e);
    }
  }

  Future<void> stop() async {
    final c = client;
    if (c == null) return;
    try {
      await c.call('disconnect', {'terminateDebuggee': true});
    } catch (_) {}
    await sub?.cancel();
    c.dispose();
    if (mounted) {
      setState(() {
        client = null;
        stopped = false;
        frames = [];
        scopes = [];
        variables = [];
      });
    }
  }

  @override
  void dispose() {
    sub?.cancel();
    client?.dispose();
    config.dispose();
    adapter.dispose();
    arguments.dispose();
    expression.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Debugger'),
    content: SizedBox(
      width: 950,
      height: 540,
      child: Column(
        children: [
          if (client == null) ...[
            TextField(
              controller: adapter,
              decoration: const InputDecoration(
                labelText: 'Adapter executable',
              ),
            ),
            TextField(
              controller: arguments,
              decoration: const InputDecoration(
                labelText: 'Adapter arguments (JSON)',
              ),
            ),
            TextField(
              controller: config,
              decoration: const InputDecoration(
                labelText: 'Launch configuration (JSON)',
              ),
            ),
            FilledButton(
              onPressed: busy ? null : start,
              child: const Text('Start debugging'),
            ),
          ] else
            Wrap(
              children: [
                for (final item in [
                  ('Continue', 'continue'),
                  ('Pause', 'pause'),
                  ('Over', 'next'),
                  ('Into', 'stepIn'),
                  ('Out', 'stepOut'),
                ])
                  TextButton(
                    onPressed: (item.$2 == 'pause' ? !stopped : stopped)
                        ? () => control(item.$2)
                        : null,
                    child: Text(item.$1),
                  ),
                TextButton(onPressed: stop, child: const Text('Stop')),
              ],
            ),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Call stack'),
                      const Divider(),
                      Expanded(
                        child: ListView(
                          children: [
                            for (final f in frames)
                              ListTile(
                                dense: true,
                                selected: f['id'] == frame,
                                title: Text('${f['name']}'),
                                subtitle: Text(
                                  '${f['source']?['path'] ?? ''}:${f['line']}',
                                ),
                                onTap: () => selectFrame(f as Map),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const VerticalDivider(),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Variables'),
                      Wrap(
                        children: [
                          for (final s in scopes)
                            TextButton(
                              onPressed: () =>
                                  loadVariables(s['variablesReference'] as int),
                              child: Text('${s['name']}'),
                            ),
                        ],
                      ),
                      Expanded(
                        child: ListView(
                          children: [
                            for (final v in variables)
                              ListTile(
                                dense: true,
                                title: Text('${v['name']}: ${v['value']}'),
                                onTap:
                                    (v['variablesReference'] as int? ?? 0) > 0
                                    ? () => loadVariables(
                                        v['variablesReference'] as int,
                                      )
                                    : null,
                              ),
                          ],
                        ),
                      ),
                      if (stopped)
                        TextField(
                          controller: expression,
                          onSubmitted: (_) => evaluate(),
                          decoration: const InputDecoration(
                            labelText: 'Evaluate expression',
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(),
          SizedBox(
            height: 90,
            child: SingleChildScrollView(
              reverse: true,
              child: SelectableText(output.join('')),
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
