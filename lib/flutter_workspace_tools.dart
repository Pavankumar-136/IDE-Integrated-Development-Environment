import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

class FlutterWorkspaceTools extends StatefulWidget {
  final String root;
  const FlutterWorkspaceTools({super.key, required this.root});
  @override
  State<FlutterWorkspaceTools> createState() => _FlutterWorkspaceToolsState();
}

class _FlutterWorkspaceToolsState extends State<FlutterWorkspaceTools> {
  final devices = <Map<String, dynamic>>[];
  final output = <String>[];
  final entry = TextEditingController(text: 'lib/main.dart');
  final testPath = TextEditingController(text: 'test');
  final scroll = ScrollController();
  Process? process;
  String? device;
  String? appId;
  String status = 'Ready';
  int requestId = 0, mode = 0, passed = 0, failed = 0;
  bool loading = false;
  @override
  void initState() {
    super.initState();
    discover();
  }

  void append(String text) {
    if (!mounted) return;
    setState(() {
      output.add(text);
      if (output.length > 3000) output.removeAt(0);
    });
  }

  Future<void> discover() async {
    setState(() => loading = true);
    try {
      final result = await Process.run(
        'flutter',
        ['devices', '--machine'],
        workingDirectory: widget.root,
        runInShell: Platform.isWindows,
      );
      if (result.exitCode != 0) throw Exception(result.stderr);
      final list = jsonDecode(result.stdout as String) as List;
      if (!mounted) return;
      setState(() {
        devices
          ..clear()
          ..addAll(list.map((e) => Map<String, dynamic>.from(e as Map)));
        if (!devices.any((d) => d['id'] == device)) {
          device = devices.isEmpty ? null : devices.first['id'] as String;
        }
        status = devices.isEmpty ? 'No devices found' : 'Ready';
      });
    } catch (e) {
      append('Device discovery: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void consume(String line, bool test) {
    dynamic data;
    try {
      data = jsonDecode(line);
    } catch (_) {
      append(line);
      return;
    }
    final events = data is List ? data : [data];
    for (final event in events) {
      if (event is! Map) continue;
      final params = event['params'];
      if (event['event'] == 'app.start' && params is Map) {
        appId = params['appId'] as String?;
      }
      if (event['event'] == 'app.started') {
        if (mounted) setState(() => status = 'Running');
      }
      if (test && event['type'] == 'testDone') {
        if (mounted) {
          setState(() {
            if (event['result'] == 'success') {
              passed++;
            } else {
              failed++;
            }
          });
        }
      }
      final message = params is Map ? params['message'] : event['message'];
      if (message != null) {
        append(message.toString());
      } else if (event['type'] == 'testStart') {
        final t = event['test'];
        if (t is Map) append('Test: ${t['name']}');
      } else if (event['type'] == 'error' || event['event'] == 'app.stop') {
        append(jsonEncode(event));
      }
    }
  }

  Future<void> launch(bool test) async {
    if (process != null || (!test && device == null)) return;
    setState(() {
      output.clear();
      passed = 0;
      failed = 0;
      appId = null;
      status = 'Starting';
    });
    try {
      final args = test
          ? [
              'test',
              '--machine',
              if (testPath.text.trim().isNotEmpty) testPath.text.trim(),
            ]
          : [
              'run',
              '--machine',
              '-d',
              device!,
              if (entry.text.trim().isNotEmpty) ...['-t', entry.text.trim()],
            ];
      final p = await Process.start(
        'flutter',
        args,
        workingDirectory: widget.root,
        runInShell: Platform.isWindows,
      );
      if (!mounted) {
        p.kill();
        return;
      }
      setState(() => process = p);
      p.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((s) => consume(s, test));
      p.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(append);
      final code = await p.exitCode;
      if (mounted && identical(process, p)) {
        setState(() {
          process = null;
          appId = null;
          status = 'Exited ($code)';
        });
        append('Process exited with code $code');
      }
    } catch (e) {
      if (mounted) setState(() => status = 'Failed');
      append('$e');
    }
  }

  void restart(bool full) {
    final p = process, id = appId;
    if (p == null || id == null) return;
    p.stdin.writeln(
      jsonEncode([
        {
          'id': ++requestId,
          'method': 'app.restart',
          'params': {'appId': id, 'fullRestart': full, 'pause': false},
        },
      ]),
    );
    append(full ? 'Hot restart requested' : 'Hot reload requested');
  }

  void stop() {
    final p = process;
    if (p == null) return;
    if (appId != null) {
      p.stdin.writeln(
        jsonEncode([
          {
            'id': ++requestId,
            'method': 'app.stop',
            'params': {'appId': appId},
          },
        ]),
      );
    } else {
      p.kill();
    }
  }

  @override
  void dispose() {
    process?.kill();
    entry.dispose();
    testPath.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Flutter tools'),
    content: SizedBox(
      width: 850,
      height: 520,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(
                value: 0,
                label: Text('Run'),
                icon: Icon(Icons.play_arrow),
              ),
              ButtonSegment(
                value: 1,
                label: Text('Tests'),
                icon: Icon(Icons.science_outlined),
              ),
            ],
            selected: {mode},
            onSelectionChanged: (s) => setState(() => mode = s.first),
          ),
          const SizedBox(height: 12),
          if (mode == 0) ...[
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: device,
                    decoration: const InputDecoration(labelText: 'Device'),
                    items: [
                      for (final d in devices)
                        DropdownMenuItem(
                          value: d['id'] as String,
                          child: Text(
                            '${d['name']} · ${d['id']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: process == null
                        ? (v) => setState(() => device = v)
                        : null,
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh devices',
                  onPressed: loading || process != null ? null : discover,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            TextField(
              controller: entry,
              decoration: const InputDecoration(labelText: 'Entry point'),
            ),
          ] else
            TextField(
              controller: testPath,
              decoration: const InputDecoration(
                labelText: 'Test file or folder',
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.icon(
                onPressed: process != null || (mode == 0 && device == null)
                    ? null
                    : () => launch(mode == 1),
                icon: const Icon(Icons.play_arrow),
                label: Text(mode == 0 ? 'Run app' : 'Run tests'),
              ),
              TextButton(
                onPressed: appId == null ? null : () => restart(false),
                child: const Text('Hot reload'),
              ),
              TextButton(
                onPressed: appId == null ? null : () => restart(true),
                child: const Text('Hot restart'),
              ),
              TextButton(
                onPressed: process == null ? null : stop,
                child: const Text('Stop'),
              ),
            ],
          ),
          Text('$status    Passed $passed    Failed $failed'),
          const Divider(),
          Expanded(
            child: Container(
              color: const Color(0xff181818),
              padding: const EdgeInsets.all(10),
              child: SingleChildScrollView(
                controller: scroll,
                reverse: true,
                child: SelectableText(
                  output.join('\n'),
                  style: const TextStyle(
                    color: Color(0xffdddddd),
                    fontFamily: 'Consolas',
                    fontSize: 12,
                  ),
                ),
              ),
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
