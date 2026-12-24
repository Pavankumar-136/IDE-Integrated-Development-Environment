import 'dart:io';

import 'package:flutter/material.dart';

import 'diff_view.dart';

Stream<File> workspaceFiles(Iterable<Directory> roots) async* {
  const skip = {'.git', '.dart_tool', 'build', 'node_modules', '.idea', '.vs'};
  final seen = <String>{};
  Future<List<FileSystemEntity>> list(Directory d) async {
    try {
      return await d.list(followLinks: false).toList();
    } catch (_) {
      return [];
    }
  }

  final queue = [...roots];
  while (queue.isNotEmpty) {
    final dir = queue.removeLast();
    if (!seen.add(dir.absolute.path.toLowerCase())) continue;
    for (final e in await list(dir)) {
      final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (skip.contains(name)) continue;
      if (e is Directory) {
        queue.add(e);
      }
      if (e is File) {
        yield e;
      }
    }
  }
}

class WorkspaceReplace extends StatefulWidget {
  final List<Directory> roots;
  final Map<String, String> open;
  const WorkspaceReplace({super.key, required this.roots, required this.open});
  @override
  State<WorkspaceReplace> createState() => _WorkspaceReplaceState();
}

class _WorkspaceReplaceState extends State<WorkspaceReplace> {
  final query = TextEditingController(), replacement = TextEditingController();
  final before = <String, String>{}, after = <String, String>{};
  final selected = <String>{};
  String? preview, error;
  bool busy = false, sensitive = false, regex = false;
  @override
  void dispose() {
    query.dispose();
    replacement.dispose();
    super.dispose();
  }

  Future<void> search() async {
    if (query.text.isEmpty || busy) return;
    setState(() {
      busy = true;
      error = null;
      before.clear();
      after.clear();
      selected.clear();
    });
    try {
      final pattern = RegExp(
        regex ? query.text : RegExp.escape(query.text),
        caseSensitive: sensitive,
      );
      await for (final f in workspaceFiles(widget.roots)) {
        try {
          if (await f.length() > 1000000) continue;
          final uri = f.uri.toString();
          final text = widget.open[uri] ?? await f.readAsString();
          if (text.contains('\x00') || !pattern.hasMatch(text)) continue;
          final changed = text.replaceAll(pattern, replacement.text);
          if (changed == text) continue;
          before[uri] = text;
          after[uri] = changed;
          selected.add(uri);
        } catch (_) {}
        if (!mounted) return;
      }
      if (mounted) setState(() => preview = after.keys.firstOrNull);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Replace across workspace'),
    content: SizedBox(
      width: 950,
      height: 530,
      child: Column(
        children: [
          TextField(
            controller: query,
            decoration: const InputDecoration(labelText: 'Find'),
          ),
          TextField(
            controller: replacement,
            decoration: const InputDecoration(labelText: 'Replace with'),
          ),
          Wrap(
            children: [
              FilterChip(
                label: const Text('Match case'),
                selected: sensitive,
                onSelected: (v) => setState(() => sensitive = v),
              ),
              FilterChip(
                label: const Text('Regular expression'),
                selected: regex,
                onSelected: (v) => setState(() => regex = v),
              ),
              TextButton(
                onPressed: busy ? null : search,
                child: const Text('Preview changes'),
              ),
            ],
          ),
          if (busy) const LinearProgressIndicator(),
          if (error != null) Text(error!),
          Expanded(
            child: Row(
              children: [
                SizedBox(
                  width: 250,
                  child: ListView(
                    children: [
                      for (final path in after.keys)
                        CheckboxListTile(
                          dense: true,
                          value: selected.contains(path),
                          title: GestureDetector(
                            onTap: () => setState(() => preview = path),
                            child: Text(
                              Uri.parse(path)
                                  .toFilePath()
                                  .split(RegExp(r'[\\/]'))
                                  .last,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          subtitle: Text(
                            Uri.parse(path).toFilePath(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              selected.add(path);
                            } else {
                              selected.remove(path);
                            }
                            preview = path;
                          }),
                        ),
                    ],
                  ),
                ),
                const VerticalDivider(),
                Expanded(
                  child: preview == null
                      ? const Center(
                          child: Text('Preview changes before applying'),
                        )
                      : SideBySideDiff(
                          before: before[preview]!,
                          after: after[preview]!,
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
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: selected.isEmpty || busy
            ? null
            : () => Navigator.pop(context, {
                for (final p in selected) p: after[p]!,
              }),
        child: const Text('Apply to editors'),
      ),
    ],
  );
}

class BulkRename extends StatefulWidget {
  final List<String> paths;
  const BulkRename({super.key, required this.paths});
  @override
  State<BulkRename> createState() => _BulkRenameState();
}

class _BulkRenameState extends State<BulkRename> {
  final find = TextEditingController(), replacement = TextEditingController();
  @override
  void dispose() {
    find.dispose();
    replacement.dispose();
    super.dispose();
  }

  Map<String, String> get changes {
    if (find.text.isEmpty) return {};
    final result = <String, String>{};
    for (final path in widget.paths) {
      final file = File(path);
      final name = file.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final next = name.replaceAll(find.text, replacement.text);
      if (next != name &&
          next.isNotEmpty &&
          !next.contains('/') &&
          !next.contains(r'\')) {
        result[path] = '${file.parent.path}${Platform.pathSeparator}$next';
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Bulk rename'),
    content: SizedBox(
      width: 600,
      height: 370,
      child: Column(
        children: [
          TextField(
            controller: find,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Find in names'),
          ),
          TextField(
            controller: replacement,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Replace with'),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final e in changes.entries)
                  ListTile(title: Text(e.key), subtitle: Text('→ ${e.value}')),
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: changes.isEmpty
            ? null
            : () => Navigator.pop(context, changes),
        child: const Text('Rename'),
      ),
    ],
  );
}
