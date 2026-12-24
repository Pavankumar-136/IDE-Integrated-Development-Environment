import 'diff_view.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

class GitPanel extends StatefulWidget {
  final String? directory;
  final Color panel;
  final Color ink;
  final Color muted;
  final VoidCallback onChanged;
  const GitPanel({
    super.key,
    required this.directory,
    required this.panel,
    required this.ink,
    required this.muted,
    required this.onChanged,
  });
  @override
  State<GitPanel> createState() => _GitPanelState();
}

class GitEntry {
  final String path, index, worktree;
  const GitEntry(this.path, this.index, this.worktree);
  bool get staged => index != ' ' && index != '?';
}

class _GitPanelState extends State<GitPanel> {
  final entries = <GitEntry>[];
  final commit = TextEditingController();
  String branch = '';
  String? error;
  bool repository = false;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void didUpdateWidget(covariant GitPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.directory != widget.directory) refresh();
  }

  @override
  void dispose() {
    commit.dispose();
    super.dispose();
  }

  Future<ProcessResult> git(List<String> args) async {
    return Process.run(
      'git',
      args,
      workingDirectory: widget.directory,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
  }

  Future<void> refresh() async {
    if (widget.directory == null) {
      if (mounted) {
        setState(() {
          entries.clear();
          repository = false;
          error = null;
        });
      }
      return;
    }
    try {
      final status = await git(['status', '--porcelain=v1', '-z']);
      if (status.exitCode != 0) {
        if (mounted) {
          setState(() {
            repository = false;
            entries.clear();
            error = null;
            branch = '';
          });
        }
        return;
      }
      final b = await git(['branch', '--show-current']);
      final parts = (status.stdout as String).split('\x00');
      final parsed = <GitEntry>[];
      for (var i = 0; i < parts.length; i++) {
        final part = parts[i];
        if (part.length < 4) continue;
        final x = part[0], y = part[1];
        parsed.add(GitEntry(part.substring(3), x, y));
        if (x == 'R' || x == 'C' || y == 'R' || y == 'C') i++;
      }
      if (mounted) {
        setState(() {
          repository = true;
          entries
            ..clear()
            ..addAll(parsed);
          branch = (b.stdout as String).trim();
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Could not run Git: $e');
    }
  }

  Future<void> action(List<String> args, {bool display = false}) async {
    if (widget.directory == null || busy) return;
    setState(() => busy = true);
    try {
      final r = await git(args);
      final text = ((r.stdout as String) + (r.stderr as String)).trim();
      if (!mounted) return;
      if (r.exitCode != 0 || display) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              r.exitCode == 0 ? 'Git output' : 'Git operation failed',
            ),
            content: SizedBox(
              width: 650,
              child: SingleChildScrollView(
                child: SelectableText(
                  text.isEmpty ? 'No output.' : text,
                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 13),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          ),
        );
      }
      await refresh();
      widget.onChanged();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String> gitText(List<String> args) async {
    final result = await git(args);
    return result.exitCode == 0 ? result.stdout as String : '';
  }

  Future<void> openDiff(GitEntry entry) async {
    try {
      final before = await gitText([
        'show',
        entry.staged ? 'HEAD:${entry.path}' : ':${entry.path}',
      ]);
      final after = entry.staged
          ? await gitText(['show', ':${entry.path}'])
          : await File.fromUri(
              Directory(widget.directory!).uri.resolve(entry.path),
            ).exists()
          ? await File.fromUri(
              Directory(widget.directory!).uri.resolve(entry.path),
            ).readAsString()
          : '';
      if (!mounted) return;
      await showDiff(
        context,
        entry.path,
        before,
        after,
        leftTitle: entry.staged ? 'HEAD' : 'Index',
        rightTitle: entry.staged ? 'Index' : 'Working file',
      );
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> hunkPicker(GitEntry entry) async {
    final diff = await gitText([
      'diff',
      if (entry.staged) '--cached',
      '--',
      entry.path,
    ]);
    final parsed = GitHunks.parse(diff);
    if (!mounted) return;
    if (parsed.hunks.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No text hunks available.')));
      return;
    }
    final chosen = <int>{};
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text('Select changes · ${entry.path}'),
          content: SizedBox(
            width: 750,
            height: 450,
            child: ListView(
              children: [
                for (var i = 0; i < parsed.hunks.length; i++)
                  CheckboxListTile(
                    value: chosen.contains(i),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: SelectableText(
                      parsed.hunks[i],
                      style: const TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 11,
                      ),
                    ),
                    onChanged: (v) => update(() {
                      if (v == true) {
                        chosen.add(i);
                      } else {
                        chosen.remove(i);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: chosen.isEmpty ? null : () => Navigator.pop(ctx, true),
              child: Text(entry.staged ? 'Unstage selected' : 'Stage selected'),
            ),
          ],
        ),
      ),
    );
    if (apply != true || !mounted) return;
    try {
      final p = await Process.start('git', [
        'apply',
        '--cached',
        if (entry.staged) '--reverse',
        '-',
      ], workingDirectory: widget.directory);
      final errors = p.stderr.transform(utf8.decoder).join();
      final out = p.stdout.drain<void>();
      p.stdin.write(
        parsed.header +
            [
              for (var i = 0; i < parsed.hunks.length; i++)
                if (chosen.contains(i)) parsed.hunks[i],
            ].join(),
      );
      await p.stdin.close();
      final code = await p.exitCode;
      await out;
      final message = await errors;
      if (code != 0 && mounted) setState(() => error = message);
      await refresh();
      widget.onChanged();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> resolveConflict(GitEntry entry) async {
    final file = File.fromUri(
      Directory(widget.directory!).uri.resolve(entry.path),
    );
    if (!await file.exists() || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => ConflictEditor(file: file),
    );
    await refresh();
    widget.onChanged();
  }

  Future<String?> ask(String title, String label) async {
    var input = '';
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          onChanged: (v) => input = v,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, input.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    return value;
  }

  Future<void> branches() async {
    try {
      final r = await git(['branch', '--format=%(refname:short)']);
      if (!mounted) return;
      final names = (r.stdout as String)
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty);
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Switch branch'),
          children: [
            for (final name in names)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, name),
                child: Text(name),
              ),
          ],
        ),
      );
      if (choice != null) await action(['switch', choice]);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> createBranch() async {
    final name = await ask('Create branch', 'Branch name');
    if (name != null && name.isNotEmpty) await action(['switch', '-c', name]);
  }

  Widget button(IconData icon, String tip, VoidCallback? fn) => IconButton(
    tooltip: tip,
    onPressed: busy ? null : fn,
    icon: Icon(icon, size: 18),
    visualDensity: VisualDensity.compact,
    color: widget.muted,
  );
  @override
  Widget build(BuildContext context) => Container(
    color: widget.panel,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            'SOURCE CONTROL',
            style: TextStyle(
              color: widget.muted,
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.2,
            ),
          ),
        ),
        if (widget.directory == null)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Open a project first.'),
          )
        else if (error != null)
          Padding(padding: const EdgeInsets.all(12), child: Text(error!))
        else if (!repository)
          Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              onPressed: busy ? null : () => action(['init']),
              child: const Text('Initialize repository'),
            ),
          )
        else ...[
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: busy ? null : branches,
                icon: const Icon(Icons.account_tree, size: 16),
                label: Text(branch.isEmpty ? 'Detached HEAD' : branch),
              ),
              button(Icons.add, 'Create branch', createBranch),
              button(Icons.refresh, 'Refresh status', refresh),
              button(
                Icons.download,
                'Pull',
                () => action(['pull'], display: true),
              ),
              button(
                Icons.upload,
                'Push',
                () => action(['push'], display: true),
              ),
              button(
                Icons.history,
                'Commit history',
                () => action([
                  'log',
                  '-30',
                  '--graph',
                  '--decorate',
                  '--oneline',
                  '--all',
                ], display: true),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: TextField(
              controller: commit,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Commit message',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: FilledButton(
              onPressed: busy || !entries.any((e) => e.staged)
                  ? null
                  : () async {
                      final message = commit.text.trim();
                      if (message.isEmpty) return;
                      await action(['commit', '-m', message], display: true);
                      if (mounted && !entries.any((e) => e.staged)) {
                        commit.clear();
                      }
                    },
              child: const Text('Commit staged changes'),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView(
              children: [
                for (final e in entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextButton(
                            onPressed: () => openDiff(e),
                            child: Text(
                              e.path,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: widget.ink),
                            ),
                          ),
                        ),
                        Text(
                          '${e.index}${e.worktree}',
                          style: TextStyle(color: widget.muted, fontSize: 11),
                        ),
                        if (e.index == 'U' ||
                            e.worktree == 'U' ||
                            e.index == 'A' && e.worktree == 'A')
                          button(
                            Icons.merge_type,
                            'Resolve conflict',
                            () => resolveConflict(e),
                          ),
                        button(
                          Icons.view_agenda_outlined,
                          'Select change hunks',
                          () => hunkPicker(e),
                        ),
                        button(
                          e.staged ? Icons.remove : Icons.add,
                          e.staged ? 'Unstage' : 'Stage',
                          () => action(
                            e.staged
                                ? ['restore', '--staged', '--', e.path]
                                : ['add', '--', e.path],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    ),
  );
}
